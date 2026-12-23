-- Rendimiento, etapa 1 (pedido de Somar, 22-dic-2026: "que la app abra más rápido", caché e índices).
-- 1) Permisos (RLS): las funciones de permiso se evaluaban fila por fila. Envueltas en (select ...) se evalúan una sola vez
--    por consulta. Mismo resultado, mucho más rápido (bandeja de WhatsApp: 105 ms → 1 ms).
alter policy wa_conv_leer on public.wa_conversaciones using (( SELECT puede_ver_whatsapp() ));
alter policy wa_msj_leer on public.wa_mensajes using (( SELECT puede_ver_whatsapp() ));
alter policy wa_respuestas_sel on public.wa_respuestas using (( SELECT puede_ver_whatsapp() ));
alter policy wa_respuestas_ins on public.wa_respuestas with check (( SELECT puede_ver_whatsapp() ));
alter policy wa_respuestas_upd on public.wa_respuestas using (( SELECT puede_ver_whatsapp() )) with check (( SELECT puede_ver_whatsapp() ));
alter policy wa_respuestas_del on public.wa_respuestas using (( SELECT puede_ver_whatsapp() ));
alter policy wa_emp_leer on public.wa_empleados using ((( SELECT puede_ver_whatsapp() ) OR (( SELECT mi_rol() AS mi_rol) = 'admin'::text)));
alter policy bot_control_leer on public.bot_control using ((( SELECT puede_ver_whatsapp() ) OR (( SELECT mi_rol() AS mi_rol) = 'admin'::text)));
alter policy bot_leads_sel_wa on public.bot_leads using (( SELECT puede_ver_whatsapp() ));
alter policy esperas_sel on public.esperas using ((( SELECT mi_rol() ) IS NOT NULL));
alter policy posteos_sel on public.posteos using ((( SELECT mi_rol() ) = ANY (ARRAY['admin'::text, 'asistente'::text])));
alter policy push_historial_admin on public.push_historial using ((( SELECT mi_rol() ) = 'admin'::text));
alter policy pv_admin on public.pagos_verificacion using ((( SELECT mi_rol() ) = 'admin'::text));
alter policy pvd_admin on public.pagos_verificacion_det using ((( SELECT mi_rol() ) = 'admin'::text));
alter policy gp_sel on public.gastos_publicidad using ((( SELECT mi_rol() ) = ANY (ARRAY['admin'::text, 'analista'::text])));
alter policy cobro_comp_leer on public.cobro_comprobantes using ((( SELECT _cobro_todo() ) OR (gestor_id = ( SELECT auth.uid() AS uid))));
alter policy cj_mov_sel on public.cj_movimientos using (( SELECT _cj_admin() ));
alter policy cj_cie_sel on public.cj_cierres using (( SELECT _cj_admin() ));
alter policy caja_audit_leer on public.caja_auditoria using (( SELECT caja_puede_operar() ));
alter policy caja_arq_cajero_all on public.caja_arqueos using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_cat_cajero on public.caja_categorias using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_etiq_cajero on public.caja_etiquetas using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_mov_cajero_all on public.caja_movimientos using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_ord_cajero_all on public.caja_ordenes using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_param_cajero on public.caja_parametros using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_pers_cajero on public.caja_personas using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_sol_cajero_update on public.caja_solicitudes using (( SELECT caja_puede_operar() )) with check (( SELECT caja_puede_operar() ));
alter policy caja_sol_gerencia_update on public.caja_solicitudes using (( SELECT caja_es_gerencia() )) with check (( SELECT caja_es_gerencia() ));
alter policy caja_sol_ver on public.caja_solicitudes using (((solicitado_por = ( SELECT auth.uid() AS uid)) OR ( SELECT caja_es_gerencia() ) OR ( SELECT caja_puede_operar() )));
alter policy cb_bitacora_leer on public.cb_bitacora using (( SELECT cb_permitido() ));
alter policy cb_usuarios_leer on public.cb_usuarios using (( SELECT cb_permitido() ));
alter policy cb_casos_todo on public.cb_casos using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_cierres_todo on public.cb_cierres using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_config_todo on public.cb_config using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_correcciones_todo on public.cb_correcciones using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_justificados_todo on public.cb_justificados using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_movimientos_todo on public.cb_movimientos using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_noauto_todo on public.cb_noauto using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_sistema_todo on public.cb_sistema using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));
alter policy cb_vinculos_todo on public.cb_vinculos using (( SELECT cb_permitido() )) with check (( SELECT cb_permitido() ));

-- 2) Bandeja de WhatsApp: se ordena por último mensaje con los vacíos al final; el índice anterior no servía para ese orden.
create index if not exists wa_conversaciones_ultimo_nl on public.wa_conversaciones (ultimo_en desc nulls last, telefono);

-- 2b) La app pide cada minuto solo las solicitudes que cambiaron (por actualizado_en).
create index if not exists solicitudes_actualizado_idx on public.solicitudes (actualizado_en, id);

-- 3) ¿Este número de WhatsApp es de un cliente? Antes limpiaba el teléfono de todos los clientes en cada consulta (238 ms);
--    con índices sobre los últimos 8 dígitos tarda 18 ms. Mismo resultado.
create index if not exists clientes_tel8_1 on public.clientes ((right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 8)));
create index if not exists clientes_tel8_2 on public.clientes ((right(regexp_replace(coalesce(telefono2, ''), '\D', '', 'g'), 8)));
create or replace function public.wa_clientes_de(p_tels text[]) returns table(tel8 text, cliente_id bigint, nombre text)
language sql stable security definer set search_path to 'public' as $f$
  with t as (select distinct right(regexp_replace(x, '\D', '', 'g'), 8) t8 from unnest(p_tels) x),
  m as (
    select t.t8, c.id, c.nombre, 1 pri from t join clientes c on right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = t.t8
    union all
    select t.t8, c.id, c.nombre, 0 pri from t join clientes c on right(regexp_replace(coalesce(c.telefono2, ''), '\D', '', 'g'), 8) = t.t8
  )
  select distinct on (m.t8) m.t8, m.id::bigint, m.nombre from m
  where auth.uid() is not null and length(m.t8) = 8
  order by m.t8, m.pri desc, m.id desc
$f$;

-- 4) Búsqueda en el historial (YIT y otras fuentes) al crear una solicitud: 303 ms → 12 ms. Mismos clientes encontrados;
--    se buscan primero los candidatos por identidad, nombre, apellidos y teléfonos con sus índices.
do $do$
declare d text := pg_get_functiondef('public.hist_buscar'::regproc);
  a1 text := E'  ), cand as (\n';
  b1 text := E'  ), ids as (\n    select x.id from hist_clientes x where d is not null and x.dni = d\n    union select x.id from hist_clientes x where nn is not null and x.nombre_n = nn\n    union select x.id from hist_clientes x where ape is not null and x.apellidos_n = ape\n    union select x.id from th join hist_clientes x on x.fuente = th.fuente and x.cod = th.cliente_cod\n  ), cand as (\n';
  a2 text := E'    from hist_clientes c left join th on th.fuente = c.fuente and th.cliente_cod = c.cod\n    where (d is not null and c.dni = d) or (nn is not null and c.nombre_n = nn) or (ape is not null and c.apellidos_n = ape) or th.cliente_cod is not null\n';
  b2 text := E'    from ids join hist_clientes c on c.id = ids.id left join th on th.fuente = c.fuente and th.cliente_cod = c.cod\n';
begin
  if position(a1 in d) = 0 or position(a2 in d) = 0 then raise exception 'hist_buscar cambió: no se aplicó el ajuste'; end if;
  d := replace(replace(d, a1, b1), a2, b2);
  execute d;
end $do$;

-- 5) Solicitudes eliminadas desde una fecha (solo los números): la app las quita de la copia guardada en el teléfono
--    sin tener que bajar todo otra vez.
create or replace function public.solicitudes_borradas_desde(p_desde timestamptz)
returns bigint[] language sql stable security definer set search_path to 'public' as $f$
  select coalesce(array_agg(solicitud_id), '{}') from solicitudes_eliminadas
   where eliminado_en >= p_desde and (select mi_rol()) is not null
$f$;
revoke all on function public.solicitudes_borradas_desde(timestamptz) from public, anon;
grant execute on function public.solicitudes_borradas_desde(timestamptz) to authenticated;

-- 6) Medición: cuánto tarda la app en mostrar la primera pantalla en cada teléfono (para comparar antes y después).
create table if not exists public.app_tiempos (
  id bigint generated always as identity primary key,
  usuario_id uuid not null default auth.uid() references public.perfiles(id) on delete cascade,
  version text, ms integer not null check (ms between 0 and 600000), desde_copia boolean, red text,
  creado_en timestamptz not null default now()
);
create index if not exists app_tiempos_fecha on public.app_tiempos (creado_en desc);
alter table public.app_tiempos enable row level security;
create policy app_tiempos_ins on public.app_tiempos for insert to authenticated with check (usuario_id = ( SELECT auth.uid() AS uid));
create policy app_tiempos_sel on public.app_tiempos for select to authenticated using ((( SELECT mi_rol() ) = 'admin'::text));
