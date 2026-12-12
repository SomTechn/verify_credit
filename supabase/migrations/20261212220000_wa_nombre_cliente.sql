-- WhatsApp: la asistente le pone al chat el nombre del cliente (como sale en la identidad).
-- Va en una columna aparte: el nombre del perfil de WhatsApp (nombre) lo sigue actualizando el webhook con cada mensaje.
alter table public.wa_conversaciones add column if not exists nombre_cliente text;
alter table public.wa_conversaciones drop constraint if exists wa_conversaciones_nombre_cliente_chk;
alter table public.wa_conversaciones add constraint wa_conversaciones_nombre_cliente_chk
  check (nombre_cliente is null or length(nombre_cliente) between 1 and 80);

create or replace function public.wa_nombrar(p_tel text, p_nombre text)
returns text language plpgsql security definer set search_path to 'public' as $$
declare v text := nullif(regexp_replace(btrim(coalesce(p_nombre, '')), '\s+', ' ', 'g'), '');
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if length(v) > 80 then raise exception 'El nombre es demasiado largo (máximo 80 letras)'; end if;
  update wa_conversaciones set nombre_cliente = v where telefono = p_tel;
  if not found then raise exception 'Conversación no encontrada'; end if;
  return v;
end $$;
revoke all on function public.wa_nombrar(text, text) from public, anon;
grant execute on function public.wa_nombrar(text, text) to authenticated;

-- El aviso a la asesora usa el nombre que puso la asistente
create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_perfil jsonb := wa_perfil_limpio(p_perfil); v_nom text; v_yo text; v_res text; v_nc int; v_ne int;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  if not wa_perfil_completo(v_perfil) then raise exception 'Complete identidad, comprobantes, sector y empresa antes de pasarlo a la asesora'; end if;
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
  v_res := concat_ws(' · ', v_perfil->>'empresa',
             concat_ws(', ', coalesce(nullif(v_perfil->>'sector', ''), v_perfil->>'colonia'), v_perfil->>'ciudad'),
             'identidad y ' || case when v_nc > 0 then v_nc || case when v_nc = 1 then ' comprobante' else ' comprobantes' end
                                    else v_ne || ' estados de cuenta' end);
  if p_asesora <> auth.uid() then
    perform private.push_directo(array[p_asesora], '💬 Cliente listo de WhatsApp: ' || v_nom,
      coalesce(v_yo || ' le pasó la conversación. ', '') || v_res, null, 'wa-pasar-' || p_tel);
  end if;
end $function$;
