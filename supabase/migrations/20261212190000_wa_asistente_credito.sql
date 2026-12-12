-- WhatsApp: la asistente de crédito revisa a los clientes nuevos antes de pasar la conversación a la asesora.
-- Completa: fotos de la identidad, comprobantes de pago (basta 1 reciente) o estados de cuenta de los últimos 2 meses,
-- sector donde vive y empresa donde trabaja. Los documentos son fotos o archivos del chat que ella marca.

-- 1) Rol nuevo: Asistente de crédito (solo ve la sección WhatsApp)
alter table public.perfiles drop constraint if exists perfiles_rol_check;
alter table public.perfiles add constraint perfiles_rol_check
  check (rol = any (array['asesor','analista','verificador','admin','cajero','solicitante','gestor','asistente']));

-- 2) Perfil del cliente y etapa de cada conversación
--    etapa: null o 'filtro' = la revisa la asistente · 'asesora' = ya la tiene la asesora · 'no_aplica' = no cumple
alter table public.wa_conversaciones add column if not exists perfil jsonb not null default '{}'::jsonb;
alter table public.wa_conversaciones add column if not exists etapa text;
alter table public.wa_conversaciones add column if not exists perfil_por uuid references public.perfiles(id) on delete set null;
alter table public.wa_conversaciones add column if not exists perfil_en timestamptz;
alter table public.wa_conversaciones add column if not exists pasado_por uuid references public.perfiles(id) on delete set null;
alter table public.wa_conversaciones add column if not exists pasado_en timestamptz;
alter table public.wa_conversaciones add column if not exists no_aplica_motivo text;
alter table public.wa_conversaciones drop constraint if exists wa_conversaciones_etapa_check;
alter table public.wa_conversaciones add constraint wa_conversaciones_etapa_check
  check (etapa is null or etapa in ('filtro','asesora','no_aplica'));

-- Documentos marcados en el chat: { "<id del mensaje>": "id_frente" | "id_reverso" | "id_ambos" | "comprobante" | "estado" }
create or replace function public.wa_docs_limpio(d jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(d) = 'object' then d else '{}'::jsonb end) as e(k, v)
  where k ~ '^[0-9]{1,18}$' and v #>> '{}' in ('id_frente','id_reverso','id_ambos','comprobante','estado')
$$;

-- Perfil completo: identidad (frente y reverso, o una foto con los dos lados), ingresos (1 comprobante de pago
-- o 2 estados de cuenta), sector donde vive (ciudad y sector o colonia) y empresa donde trabaja
create or replace function public.wa_perfil_completo(p jsonb)
returns boolean language sql immutable as $$
  with d as (select v #>> '{}' as t from jsonb_each(public.wa_docs_limpio(p->'docs')) as e(k, v))
  select coalesce(nullif(trim(p->>'empresa'), '') is not null
     and nullif(trim(p->>'ciudad'), '') is not null
     and (nullif(trim(p->>'sector'), '') is not null or nullif(trim(p->>'colonia'), '') is not null)
     and (exists (select 1 from d where t = 'id_ambos')
          or (exists (select 1 from d where t = 'id_frente') and exists (select 1 from d where t = 'id_reverso')))
     and ((select count(*) from d where t = 'comprobante') >= 1 or (select count(*) from d where t = 'estado') >= 2), false)
$$;

-- Solo guarda los datos del perfil que se conocen (sin otros campos)
create or replace function public.wa_perfil_limpio(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, case when k = 'docs' then public.wa_docs_limpio(v) else v end), '{}'::jsonb)
  from jsonb_each(coalesce(p, '{}'::jsonb)) as e(k, v)
  where k in ('empresa','puesto','antiguedad','ciudad','sector','colonia','nota','docs')
    and v is not null and v <> 'null'::jsonb and v <> '""'::jsonb
$$;

-- 3) Guardar el perfil (la asistente o el administrador; también la asesora que tiene la conversación)
create or replace function public.wa_guardar_perfil(p_tel text, p_perfil jsonb)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if length(coalesce(p_perfil::text, '')) > 8000 then raise exception 'El perfil es demasiado largo'; end if;
  update wa_conversaciones set perfil = wa_perfil_limpio(p_perfil), perfil_por = auth.uid(), perfil_en = now()
   where telefono = p_tel;
  if not found then raise exception 'Conversación no encontrada'; end if;
end $$;

-- 4) Pasar la conversación a la asesora: exige el perfil completo, la deja a su nombre y le avisa
create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb)
returns void language plpgsql security definer set search_path to 'public' as $$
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
  returning coalesce(nombre, telefono) into v_nom;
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
end $$;

-- 5) No aplica (con motivo) y volver a revisar
create or replace function public.wa_no_aplica(p_tel text, p_motivo text, p_perfil jsonb)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo'; end if;
  update wa_conversaciones set etapa = 'no_aplica', no_aplica_motivo = left(trim(p_motivo), 300),
         perfil = wa_perfil_limpio(p_perfil), perfil_por = auth.uid(), perfil_en = now(), pasado_por = auth.uid(), pasado_en = now()
   where telefono = p_tel;
  if not found then raise exception 'Conversación no encontrada'; end if;
end $$;

create or replace function public.wa_volver_a_filtro(p_tel text)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  update wa_conversaciones set etapa = 'filtro', no_aplica_motivo = null, pasado_por = null, pasado_en = null where telefono = p_tel;
  if not found then raise exception 'Conversación no encontrada'; end if;
end $$;

revoke all on function public.wa_guardar_perfil(text, jsonb) from public, anon;
revoke all on function public.wa_pasar_asesora(text, uuid, jsonb) from public, anon;
revoke all on function public.wa_no_aplica(text, text, jsonb) from public, anon;
revoke all on function public.wa_volver_a_filtro(text) from public, anon;
grant execute on function public.wa_guardar_perfil(text, jsonb) to authenticated;
grant execute on function public.wa_pasar_asesora(text, uuid, jsonb) to authenticated;
grant execute on function public.wa_no_aplica(text, text, jsonb) to authenticated;
grant execute on function public.wa_volver_a_filtro(text) to authenticated;

-- 6) Quien ve los chats también ve lo que el bot anotó del cliente (para llenar el perfil)
drop policy if exists bot_leads_sel_wa on public.bot_leads;
create policy bot_leads_sel_wa on public.bot_leads for select to authenticated using (public.puede_ver_whatsapp());
