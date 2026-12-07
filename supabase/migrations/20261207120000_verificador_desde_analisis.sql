-- Verificador asignado desde que el asesor envía la solicitud a análisis (clientes nuevos, obligatorio).
-- El verificador contacta al cliente y agenda la visita mientras se analiza; la visita se hace al pasar a Por verificar.

alter table public.solicitudes
  add column if not exists precontacto_en timestamptz,
  add column if not exists precontacto_por uuid references public.perfiles(id),
  add column if not exists precontacto_resultado text,
  add column if not exists precontacto_nota text;

-- Enviar a análisis: ahora recibe el verificador (obligatorio para cliente nuevo)
drop function if exists public.enviar_analisis(bigint);
create or replace function public.enviar_analisis(p_id bigint, p_verificador uuid default null)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; n int; fal text[]; v uuid; v_nombre text;
begin
  if not tiene_rol('asesor') then raise exception 'Sin permiso'; end if;
  s := _bloquear(p_id);
  if s.estado <> 'borrador' then raise exception 'La solicitud ya no está en borrador'; end if;
  if s.tipo = 'refinanciamiento' and _cliente_preferencial(s.dni, s.cartera_id) then
    raise exception 'Los clientes de la cartera preferencial no tienen opción a refinanciamiento'; end if;
  if s.tipo = 'nuevo' then
    select count(*) into n from ingresos where solicitud_id = p_id and categoria = 'salario';
    if n = 0 then raise exception 'Agregue al menos un ingreso (salario) antes de enviar a análisis'; end if;
    if s.creado_en >= timestamptz '2026-11-27 18:05:00+00' then
      fal := hoja_faltan(s);
      if cardinality(fal) > 0 then raise exception 'Complete la hoja de solicitud antes de enviar a análisis. Falta: %', array_to_string(fal, ', '); end if;
    end if;
    v := coalesce(p_verificador, s.verificador_id);
    if v is null then raise exception 'Elija el verificador que contactará al cliente'; end if;
    if not exists (select 1 from perfiles where id = v and rol in ('verificador','admin') and activo) then
      raise exception 'Verificador no válido'; end if;
  elsif s.tipo in ('cambio_modalidad','reestructuracion') then
    if s.plazo_meses is null or s.saldo_capital is null or s.saldo_intereses is null or (s.tipo = 'reestructuracion' and s.tasa_nivelado is null) then
      raise exception 'Complete los datos de la negociación: plazo, tasa, capital e intereses'; end if;
    if s.contrato_firmado_path is null then raise exception 'Suba el contrato firmado para enviar la solicitud a análisis'; end if;
  end if;
  update solicitudes set estado = 'en_analisis', enviado_analisis_en = now(),
    verificador_id = coalesce(v, verificador_id) where id = p_id;
  perform _evento(p_id, 'enviada_analisis', 'borrador', 'en_analisis', null);
  if v is not null and v is distinct from s.verificador_id then
    select nombre into v_nombre from perfiles where id = v;
    perform _evento(p_id, 'verificador_asignado', null, null, v_nombre);
    if v <> auth.uid() then
      perform private.push_directo(array[v], 'Próxima visita asignada',
        s.nombre_cliente || ' · en análisis. Contacte al cliente y agende la visita.', p_id, 'pre' || p_id);
    end if;
  end if;
end $function$;
revoke all on function public.enviar_analisis(bigint, uuid) from public, anon;
grant execute on function public.enviar_analisis(bigint, uuid) to authenticated;

-- Cambiar el verificador también mientras está en análisis o aprobada (asesor y analista)
create or replace function public.asignar_verificador(p_id bigint, p_verificador uuid)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; v_nombre text;
begin
  s := _bloquear(p_id);
  if s.estado not in ('borrador','en_analisis','aprobada','por_verificar') then raise exception 'Solo aplica a solicitudes en curso'; end if;
  if s.estado in ('borrador','en_analisis') and not tiene_rol('analista','asesor') then raise exception 'Sin permiso'; end if;
  if not tiene_rol('analista','asesor') then
    if not (tiene_rol('verificador') and s.verificador_id is null and p_verificador = auth.uid()) then
      raise exception 'Sin permiso'; end if;
  end if;
  if p_verificador is null and s.tipo = 'nuevo' and s.estado in ('en_analisis','aprobada') then
    raise exception 'La solicitud debe tener un verificador asignado'; end if;
  if p_verificador is not null and not exists (select 1 from perfiles where id = p_verificador and rol in ('verificador','admin') and activo) then
    raise exception 'Verificador no válido'; end if;
  update solicitudes set verificador_id = p_verificador where id = p_id;
  select nombre into v_nombre from perfiles where id = p_verificador;
  perform _evento(p_id, 'verificador_asignado', null, null, coalesce(v_nombre, 'Sin asignar'));
  -- En por_verificar el aviso lo manda push_evento; antes de eso se avisa aquí
  if s.estado in ('en_analisis','aprobada') and p_verificador is not null and p_verificador is distinct from s.verificador_id and p_verificador <> auth.uid() then
    perform private.push_directo(array[p_verificador], 'Próxima visita asignada',
      s.nombre_cliente || case when s.estado = 'aprobada' then ' · aprobada.' else ' · en análisis.' end || ' Contacte al cliente y agende la visita.', p_id, 'pre' || p_id);
  end if;
  if s.estado in ('en_analisis','aprobada') and s.verificador_id is not null and s.verificador_id is distinct from p_verificador and s.verificador_id <> auth.uid() then
    perform private.push_directo(array[s.verificador_id], 'Visita reasignada', s.nombre_cliente || ' ya no está a su cargo.', p_id, 'pre' || p_id);
  end if;
end $function$;

-- El verificador anota el contacto previo con el cliente
create or replace function public.registrar_precontacto(p_id bigint, p_resultado text, p_nota text default null)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; et text;
begin
  s := _bloquear(p_id);
  if not (s.verificador_id = auth.uid() or tiene_rol('admin')) then raise exception 'Solo el verificador asignado puede registrar el contacto'; end if;
  if s.estado not in ('borrador','en_analisis','aprobada','por_verificar') then raise exception 'La solicitud ya no está en curso'; end if;
  et := case p_resultado when 'agendado' then 'Visita agendada' when 'contactado' then 'Cliente contactado'
                         when 'no_contesta' then 'No contesta' when 'numero_malo' then 'Número equivocado' end;
  if et is null then raise exception 'Elija el resultado del contacto'; end if;
  if p_resultado = 'agendado' and length(trim(coalesce(p_nota, ''))) = 0 then raise exception 'Indique el día y la hora acordados'; end if;
  update solicitudes set precontacto_en = now(), precontacto_por = auth.uid(), precontacto_resultado = p_resultado,
    precontacto_nota = nullif(trim(coalesce(p_nota, '')), '') where id = p_id;
  perform _evento(p_id, 'precontacto', null, null, et || coalesce(': ' || nullif(trim(p_nota), ''), ''));
end $function$;
revoke all on function public.registrar_precontacto(bigint, text, text) from public, anon;
grant execute on function public.registrar_precontacto(bigint, text, text) to authenticated;

-- Si se deniega o el cliente desiste antes de la visita, se avisa al verificador para que no vaya
create or replace function private.tg_aviso_verif_cancelada()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  if new.verificador_id is not null and old.estado in ('borrador','en_analisis','aprobada')
     and new.estado in ('denegada','desistida') and new.verificador_id is distinct from auth.uid() then
    perform private.push_directo(array[new.verificador_id], 'Ya no visite a ' || new.nombre_cliente,
      case when new.estado = 'denegada' then 'La solicitud fue denegada en análisis.' else 'El cliente desistió de la solicitud.' end, new.id, 'pre' || new.id);
  end if;
  return null;
exception when others then return null;
end $function$;
drop trigger if exists aviso_verif_cancelada on public.solicitudes;
create trigger aviso_verif_cancelada after update of estado on public.solicitudes
  for each row execute function private.tg_aviso_verif_cancelada();
