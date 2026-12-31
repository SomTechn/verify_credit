-- =====================================================================================================
-- VerifyCredit · Cerrar caso: resultados y motivos según el tipo de gestión (pedido de Somar 30-dic-2026)
-- «según el tipo de gestión así deben salir las opciones»: refinanciamiento → pagos tardíos, crédito bloqueado,
-- pasó a presencial, sin disponible; reingreso → crédito bloqueado, pasó a presencial, terminó en arreglo,
-- mal historial; cobro → estado de cuenta (y otros propuestos).
-- Columna aplica (text[]): claves de tipo de gestión (submotivo) o de motivo donde sale la opción.
-- Vacía = sale en todos. Los casos viejos conservan su motivo guardado (no se borra ni renombra nada).
-- =====================================================================================================

alter table public.wa_tipificaciones add column if not exists aplica text[];

create or replace function private.wa_tip_aplica(p_aplica text[], p_motivo text, p_submotivo text) returns boolean
language sql immutable as $$
  select p_aplica is null or cardinality(p_aplica) = 0 or p_submotivo = any(p_aplica) or p_motivo = any(p_aplica)
$$;

-- Motivos nuevos de «No califica» (refinanciamiento, reingreso y demás clientes con historial)
insert into public.wa_tipificaciones (tipo, clave, nombre, padre, orden, aplica) values
  ('perdida','pagos_tardios','Pagos tardíos','no_califica',20, array['refinanciamiento','cambio_modalidad','reestructuracion']),
  ('perdida','credito_bloqueado','Crédito bloqueado','no_califica',21, array['refinanciamiento','reingreso','cambio_modalidad','reestructuracion']),
  ('perdida','paso_presencial','Pasó a presencial','no_califica',22, array['refinanciamiento','reingreso','cambio_modalidad']),
  ('perdida','sin_disponible','Sin disponible','no_califica',23, array['refinanciamiento','cambio_modalidad']),
  ('perdida','termino_arreglo','Terminó en arreglo','no_califica',24, array['reingreso']),
  ('perdida','mal_historial','Mal historial','no_califica',25, array['reingreso','reestructuracion'])
on conflict (tipo, clave) do nothing;

-- Los motivos que ya existían son de nuevo ingreso; «Otro» sale en todos
update public.wa_tipificaciones set aplica = array['nuevo_ingreso']
 where tipo = 'perdida' and padre = 'no_califica' and clave <> 'otro_nc' and aplica is null
   and clave not in ('pagos_tardios','credito_bloqueado','paso_presencial','sin_disponible','termino_arreglo','mal_historial');

-- Resultados de cobro (propuesta; el admin puede desactivar los que no quiera). Orden negativo: salen primero
insert into public.wa_tipificaciones (tipo, clave, nombre, padre, orden, aplica) values
  ('resultado','estado_cuenta','Se envió estado de cuenta',null,-4, array['cobros']),
  ('resultado','pago_confirmado','Pago confirmado',null,-3, array['cobros']),
  ('resultado','arreglo_acordado','Arreglo de pago acordado',null,-2, array['cobros']),
  ('resultado','constancia_enviada','Se envió constancia',null,-1, array['cobros'])
on conflict (tipo, clave) do nothing;

-- «No califica» y «No le interesó» no aplican a cobro
update public.wa_tipificaciones set aplica = array['credito','atencion']
 where tipo = 'resultado' and clave in ('no_califica','no_interesa') and aplica is null;

-- Varios porqués por caso (pedido de Somar 30-dic: "se puede elegir más de una opción … por la zona y por el rubro o el ingreso").
-- tip_perdidas guarda todos; tip_perdida sigue con el primero para lo que ya lo lee.
alter table public.wa_casos add column if not exists tip_perdidas text[];

-- Cerrar caso valida que el resultado y los porqués correspondan al tipo de gestión y acepta varios porqués.
-- De paso: el aviso del chat ya no repite el resultado («Sin respuesta: Sin respuesta»).
drop function if exists public.wa_cerrar_caso(text, text, text, text, text, text, jsonb);
create or replace function public.wa_cerrar_caso(p_tel text, p_motivo text, p_submotivo text, p_resultado text, p_perdida text, p_nota text,
                                                 p_perfil jsonb default null, p_perdidas text[] default null)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v bigint; v_res text; v_per text; v_txt text; v_lista text[]; n int; m int;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede cerrar casos'; end if;
  perform private.wa_tip_valida(p_motivo, p_submotivo);
  select nombre into v_res from wa_tipificaciones where tipo = 'resultado' and clave = p_resultado and activo and clave <> 'asesor'
     and private.wa_tip_aplica(aplica, p_motivo, p_submotivo);
  if v_res is null then raise exception 'Elija el resultado'; end if;
  if p_resultado in ('no_califica','no_interesa') then
    select array_agg(distinct x) into v_lista from unnest(coalesce(nullif(p_perdidas, '{}'), array[p_perdida])) x where x is not null and x <> '';
    if v_lista is null then raise exception 'Elija el motivo'; end if;
    m := cardinality(v_lista);
    select count(*), string_agg(t.nombre, ', ' order by t.orden, t.nombre), array_agg(t.clave order by t.orden, t.nombre) into n, v_per, v_lista
      from wa_tipificaciones t
     where t.tipo = 'perdida' and t.clave = any(v_lista) and t.padre = p_resultado and t.activo and private.wa_tip_aplica(t.aplica, p_motivo, p_submotivo);
    if n is distinct from m or n = 0 then raise exception 'Elija el motivo'; end if;
  end if;
  v := private.wa_caso_actual(p_tel);
  if v is null then raise exception 'Conversación no encontrada'; end if;
  update wa_casos set tip_motivo = p_motivo, tip_submotivo = p_submotivo, tip_resultado = p_resultado,
         tip_perdida = v_lista[1], tip_perdidas = v_lista,
         tip_nota = nullif(left(trim(coalesce(p_nota, '')), 300), ''), tip_por = auth.uid(), tip_en = now(), tip_auto = false
   where id = v;
  v_txt := left(concat_ws(': ', coalesce(v_per, v_res), nullif(trim(coalesce(p_nota, '')), '')), 300);
  update wa_conversaciones set etapa = case when p_resultado = 'no_califica' then 'no_aplica' else 'cerrado' end,
         no_aplica_motivo = case when p_resultado = 'no_califica' then v_txt else left(concat_ws(': ', v_res, v_per, nullif(trim(coalesce(p_nota, '')), '')), 300) end,
         perfil = case when p_perfil is null then perfil else wa_perfil_limpio(p_perfil) end,
         perfil_por = case when p_perfil is null then perfil_por else auth.uid() end,
         perfil_en = case when p_perfil is null then perfil_en else now() end,
         pasado_por = auth.uid(), pasado_en = now()
   where telefono = p_tel;
end $function$;
revoke all on function public.wa_cerrar_caso(text, text, text, text, text, text, jsonb, text[]) from public, anon;
grant execute on function public.wa_cerrar_caso(text, text, text, text, text, text, jsonb, text[]) to authenticated;
revoke all on function private.wa_tip_aplica(text[], text, text) from public, anon, authenticated;

-- Al volver al asesor o a revisión se borran también los porqués
create or replace function private.wa_caso_etapa()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v bigint; modo text := coalesce(current_setting('wa.cierre_auto', true), '');
begin
  if modo = 'deshacer' then return null; end if;
  if new.etapa is not distinct from old.etapa and new.pasado_en is not distinct from old.pasado_en then return null; end if;
  select id into v from wa_casos where telefono = new.telefono order by (cerrado_en is null) desc, inicio desc limit 1;
  if v is null then return null; end if;
  if new.etapa = 'asesora' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'asesora', motivo = null,
           asesor_id = new.atendido_por, asesor_resp_en = null, cerrado_en = case when cierre in ('no_aplica','cerrado') then null else cerrado_en end,
           cierre = case when cierre in ('no_aplica','cerrado') then null else cierre end,
           tip_resultado = 'asesor', tip_perdida = null, tip_perdidas = null, seg_en = null, seg_cierre_en = null, seg_manual = false
     where id = v;
  elsif new.etapa = 'no_aplica' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'no_aplica',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'no_aplica',
           tip_resultado = coalesce(tip_resultado, 'no_califica'), seg_en = null, seg_cierre_en = null, seg_manual = false where id = v;
  elsif new.etapa = 'cerrado' and modo = '1' then
    update wa_casos set resultado = 'cerrado', motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'cerrado',
           seg_en = null, seg_cierre_en = null, seg_manual = false
     where id = v and cerrado_en is null;
  elsif new.etapa = 'cerrado' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'cerrado',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'cerrado',
           seg_en = null, seg_cierre_en = null, seg_manual = false where id = v;
  elsif new.etapa = 'filtro' and old.etapa in ('asesora','no_aplica','cerrado') then
    update wa_casos set revisado_en = null, revisado_por = null, resultado = null, motivo = null, asesor_id = null, asesor_resp_en = null,
           cerrado_en = case when cierre = 'solicitud' then cerrado_en else null end, cierre = case when cierre = 'solicitud' then cierre else null end,
           tip_resultado = null, tip_perdida = null, tip_perdidas = null, tip_nota = null, seg_n = 0
     where id = v;
  end if;
  return null;
end $function$;

-- La ficha y Calidad de la atención reciben todos los porqués
create or replace function public.wa_tip_info(p_tel text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare k wa_casos;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  select * into k from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  return jsonb_build_object('caso', k.id, 'inicio', k.inicio, 'cerrado_en', k.cerrado_en,
    'motivo', k.tip_motivo, 'submotivo', k.tip_submotivo, 'resultado', k.tip_resultado, 'perdida', k.tip_perdida, 'perdidas', k.tip_perdidas, 'nota', k.tip_nota,
    'por', k.tip_por, 'en', k.tip_en, 'auto', coalesce(k.tip_auto, false), 'sugerida', wa_tip_sugerida(p_tel));
end $function$;

create or replace function public.wa_calidad(p_desde date, p_hasta date)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if not ((select mi_rol()) = 'admin' or exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and 'gerente' = any(coalesce(p.roles_extra, '{}')))) then
    raise exception 'Solo el administrador o la gerencia';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.inicio desc) from (
    select k.id, k.telefono, k.inicio, k.fuera_horario, k.ultimo_cliente_en, k.primera_resp_en, k.primera_resp_autor, k.primera_resp_por,
           k.humano_primera_en, k.humano_primera_por, k.bot_filtro_en, k.revisado_en, k.revisado_por, k.resultado, k.motivo,
           k.asesor_id, k.asesor_resp_en, k.solicitud_id, k.solicitud_en, k.cerrado_en, k.cierre,
           k.ia_puntaje, k.ia_resumen, k.ia_detalle, k.ia_en, k.ia_error,
           k.tip_motivo, k.tip_submotivo, k.tip_resultado, k.tip_perdida, k.tip_perdidas, k.tip_nota, k.tip_por, k.tip_en, k.tip_auto,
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
       and coalesce(k.cierre, '') <> 'empleado'
       and not private.wa_es_empleado(k.telefono)
  ) x), '[]'::jsonb);
end $function$;
