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

-- Cerrar caso valida que el resultado y el motivo correspondan al tipo de gestión.
-- De paso: el aviso del chat ya no repite el resultado («Sin respuesta: Sin respuesta»).
create or replace function public.wa_cerrar_caso(p_tel text, p_motivo text, p_submotivo text, p_resultado text, p_perdida text, p_nota text, p_perfil jsonb DEFAULT NULL::jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v bigint; v_res text; v_per text; v_txt text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede cerrar casos'; end if;
  perform private.wa_tip_valida(p_motivo, p_submotivo);
  select nombre into v_res from wa_tipificaciones where tipo = 'resultado' and clave = p_resultado and activo and clave <> 'asesor'
     and private.wa_tip_aplica(aplica, p_motivo, p_submotivo);
  if v_res is null then raise exception 'Elija el resultado'; end if;
  if p_resultado in ('no_califica','no_interesa') then
    select nombre into v_per from wa_tipificaciones where tipo = 'perdida' and clave = p_perdida and padre = p_resultado and activo
       and private.wa_tip_aplica(aplica, p_motivo, p_submotivo);
    if v_per is null then raise exception 'Elija el motivo'; end if;
  end if;
  v := private.wa_caso_actual(p_tel);
  if v is null then raise exception 'Conversación no encontrada'; end if;
  update wa_casos set tip_motivo = p_motivo, tip_submotivo = p_submotivo, tip_resultado = p_resultado,
         tip_perdida = case when p_resultado in ('no_califica','no_interesa') then p_perdida end,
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
