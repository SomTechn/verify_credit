-- Tipificación de los casos de WhatsApp (pedido de Somar 14-dic-2026, fase 1 del centro de atención).
-- Cada caso lleva motivo, submotivo y resultado. El sistema propone el submotivo cruzando el teléfono con clientes,
-- préstamos y solicitudes; la asistente lo confirma. No se cierra un caso sin resultado.

-- 1) Catálogo editable por el administrador
create table if not exists public.wa_tipificaciones (
  id serial primary key,
  tipo text not null check (tipo in ('motivo','submotivo','resultado','perdida')),
  clave text not null,
  nombre text not null,
  padre text,
  orden int not null default 0,
  activo boolean not null default true,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references perfiles(id) on delete set null,
  unique (tipo, clave)
);
alter table public.wa_tipificaciones enable row level security;
drop policy if exists wa_tip_leer on public.wa_tipificaciones;
create policy wa_tip_leer on public.wa_tipificaciones for select to authenticated using (true);
drop policy if exists wa_tip_admin on public.wa_tipificaciones;
create policy wa_tip_admin on public.wa_tipificaciones for all to authenticated
  using ((select mi_rol()) = 'admin') with check ((select mi_rol()) = 'admin');

insert into public.wa_tipificaciones (tipo, clave, nombre, padre, orden) values
  ('motivo','credito','Crédito',null,1),
  ('motivo','cobros','Cobros',null,2),
  ('motivo','atencion','Atención al cliente',null,3),
  ('submotivo','nuevo_ingreso','Nuevo ingreso','credito',1),
  ('submotivo','reingreso','Reingreso','credito',2),
  ('submotivo','refinanciamiento','Refinanciamiento','credito',3),
  ('submotivo','cambio_modalidad','Cambio de modalidad','credito',4),
  ('submotivo','reestructuracion','Reestructuración','credito',5),
  ('submotivo','consulta_estado','Consulta de estado','credito',6),
  ('submotivo','pago','Pago de cuota','cobros',1),
  ('submotivo','arreglo','Arreglo de pago','cobros',2),
  ('submotivo','saldo','Saldo o cancelación','cobros',3),
  ('submotivo','constancia','Constancia','cobros',4),
  ('submotivo','reclamo','Reclamo','atencion',1),
  ('submotivo','informacion','Información general','atencion',2),
  ('submotivo','otro','Otro','atencion',3),
  ('resultado','asesor','Pasado al asesor',null,1),
  ('resultado','no_califica','No califica',null,2),
  ('resultado','sin_respuesta','Sin respuesta',null,3),
  ('resultado','no_interesa','No le interesó',null,4),
  ('resultado','derivado','Derivado a cobros o atención',null,5),
  ('resultado','duplicado','Duplicado',null,6),
  ('perdida','zona_roja','Vive en zona roja','no_califica',1),
  ('perdida','ingreso','Ingreso menor a L 13,000','no_califica',2),
  ('perdida','sin_comprobantes','Sin comprobantes','no_califica',3),
  ('perdida','sin_trabajo','No tiene trabajo formal','no_califica',4),
  ('perdida','antiguedad','Poca antigüedad','no_califica',5),
  ('perdida','historico','Histórico con arreglo o rechazo','no_califica',6),
  ('perdida','edad','Edad','no_califica',7),
  ('perdida','otro_nc','Otro','no_califica',8),
  ('perdida','monto','El monto','no_interesa',1),
  ('perdida','tasa','La tasa','no_interesa',2),
  ('perdida','plazo','El plazo','no_interesa',3),
  ('perdida','otra_financiera','Se fue con otra financiera','no_interesa',4),
  ('perdida','otro_ni','Otro','no_interesa',5)
on conflict (tipo, clave) do nothing;

-- 2) Columnas de tipificación en los casos y nueva etapa «cerrado»
alter table public.wa_casos
  add column if not exists tip_motivo text,
  add column if not exists tip_submotivo text,
  add column if not exists tip_resultado text,
  add column if not exists tip_perdida text,
  add column if not exists tip_nota text,
  add column if not exists tip_por uuid references perfiles(id) on delete set null,
  add column if not exists tip_en timestamptz,
  add column if not exists tip_auto boolean not null default false;

alter table public.wa_conversaciones drop constraint if exists wa_conversaciones_etapa_check;
alter table public.wa_conversaciones add constraint wa_conversaciones_etapa_check
  check (etapa is null or etapa in ('filtro','asesora','no_aplica','cerrado'));
alter table public.wa_casos drop constraint if exists wa_casos_cierre_check;
alter table public.wa_casos add constraint wa_casos_cierre_check check (cierre in ('solicitud','no_aplica','sin_respuesta','cerrado'));
alter table public.wa_casos drop constraint if exists wa_casos_resultado_check;
alter table public.wa_casos add constraint wa_casos_resultado_check check (resultado in ('asesora','no_aplica','cerrado'));

-- 3) Caso actual de un teléfono (el abierto o, si no hay, el más reciente). Si el chat no tiene caso, se crea.
create or replace function private.wa_caso_actual(p_tel text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint; c wa_conversaciones;
begin
  select id into v from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v is not null then return v; end if;
  select * into c from wa_conversaciones where telefono = p_tel;
  if c.telefono is null then return null; end if;
  insert into wa_casos (telefono, inicio, ultimo_cliente_en, fuera_horario)
  values (p_tel, coalesce(c.creado_en, now()), c.ultimo_en, not public.es_hora_laboral(coalesce(c.creado_en, now())))
  returning id into v;
  return v;
end $$;

-- 4) Propuesta del sistema: cruza el teléfono con clientes, préstamos, solicitudes y el bot
create or replace function public.wa_tip_sugerida(p_tel text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
        v_cli bigint; v_nom text; p record; v_canc int; v_sol text; v_lead text;
begin
  if auth.uid() is null or not puede_ver_whatsapp() then return null; end if;
  if length(t8) < 8 then return jsonb_build_object('motivo','credito','submotivo','nuevo_ingreso','razon','Número sin datos'); end if;
  select c.id, c.nombre into v_cli, v_nom from clientes c
   where right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t8 or right(regexp_replace(coalesce(c.telefono2,''),'\D','','g'),8) = t8
   order by (right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t8) desc, c.id desc limit 1;
  -- Solicitud en curso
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

-- 5) Tipificación del caso actual + propuesta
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

-- Valida motivo y submotivo contra el catálogo
create or replace function private.wa_tip_valida(p_motivo text, p_submotivo text) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from wa_tipificaciones where tipo = 'motivo' and clave = p_motivo and activo) then raise exception 'Elija el motivo'; end if;
  if not exists (select 1 from wa_tipificaciones where tipo = 'submotivo' and clave = p_submotivo and padre = p_motivo and activo) then raise exception 'Elija el tipo de gestión'; end if;
end $$;

create or replace function public.wa_tipificar(p_tel text, p_motivo text, p_submotivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede tipificar'; end if;
  perform private.wa_tip_valida(p_motivo, p_submotivo);
  v := private.wa_caso_actual(p_tel);
  if v is null then raise exception 'Conversación no encontrada'; end if;
  update wa_casos set tip_motivo = p_motivo, tip_submotivo = p_submotivo, tip_por = auth.uid(), tip_en = now(), tip_auto = false where id = v;
end $$;

-- 6) Cerrar el caso: resultado obligatorio; «No califica» y «No le interesó» piden el motivo
create or replace function public.wa_cerrar_caso(p_tel text, p_motivo text, p_submotivo text, p_resultado text, p_perdida text, p_nota text, p_perfil jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
declare v bigint; v_res text; v_per text; v_txt text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede cerrar casos'; end if;
  perform private.wa_tip_valida(p_motivo, p_submotivo);
  select nombre into v_res from wa_tipificaciones where tipo = 'resultado' and clave = p_resultado and activo and clave <> 'asesor';
  if v_res is null then raise exception 'Elija el resultado'; end if;
  if p_resultado in ('no_califica','no_interesa') then
    select nombre into v_per from wa_tipificaciones where tipo = 'perdida' and clave = p_perdida and padre = p_resultado and activo;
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
         no_aplica_motivo = case when p_resultado = 'no_califica' then v_txt else left(concat_ws(': ', v_res, v_txt), 300) end,
         perfil = case when p_perfil is null then perfil else wa_perfil_limpio(p_perfil) end,
         perfil_por = case when p_perfil is null then perfil_por else auth.uid() end,
         perfil_en = case when p_perfil is null then perfil_en else now() end,
         pasado_por = auth.uid(), pasado_en = now()
   where telefono = p_tel;
end $$;

-- 7) Volver a revisar también desde «cerrado»
create or replace function public.wa_volver_a_filtro(p_tel text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  update wa_conversaciones set etapa = 'filtro', no_aplica_motivo = null, pasado_por = null, pasado_en = null where telefono = p_tel;
  if not found then raise exception 'Conversación no encontrada'; end if;
end $$;

-- 8) La etapa de la conversación mueve el caso (se agrega «cerrado» y el resultado de la tipificación)
create or replace function private.wa_caso_etapa() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if new.etapa is not distinct from old.etapa and new.pasado_en is not distinct from old.pasado_en then return null; end if;
  select id into v from wa_casos where telefono = new.telefono order by (cerrado_en is null) desc, inicio desc limit 1;
  if v is null then return null; end if;
  if new.etapa = 'asesora' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'asesora', motivo = null,
           asesor_id = new.atendido_por, asesor_resp_en = null, cerrado_en = case when cierre in ('no_aplica','cerrado') then null else cerrado_en end,
           cierre = case when cierre in ('no_aplica','cerrado') then null else cierre end,
           tip_resultado = 'asesor', tip_perdida = null
     where id = v;
  elsif new.etapa = 'no_aplica' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'no_aplica',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'no_aplica',
           tip_resultado = coalesce(tip_resultado, 'no_califica') where id = v;
  elsif new.etapa = 'cerrado' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'cerrado',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'cerrado' where id = v;
  elsif new.etapa = 'filtro' and old.etapa in ('asesora','no_aplica','cerrado') then
    update wa_casos set revisado_en = null, revisado_por = null, resultado = null, motivo = null, asesor_id = null, asesor_resp_en = null,
           cerrado_en = case when cierre = 'solicitud' then cerrado_en else null end, cierre = case when cierre = 'solicitud' then cierre else null end,
           tip_resultado = null, tip_perdida = null, tip_nota = null
     where id = v;
  end if;
  return null;
end $$;

-- 9) Si el cliente vuelve a escribir a un chat cerrado (sin respuesta, duplicado, etc.), el chat vuelve a revisión
create or replace function private.wa_caso_mensaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if new.autor = 'cliente' then
    v := private.wa_caso_de(new.telefono, new.enviado_en, true);
    if v is not null then update wa_casos set ultimo_cliente_en = greatest(coalesce(ultimo_cliente_en, new.enviado_en), new.enviado_en) where id = v; end if;
    update wa_conversaciones set etapa = 'filtro', no_aplica_motivo = null, pasado_por = null, pasado_en = null
     where telefono = new.telefono and etapa = 'cerrado';
    return null;
  end if;
  v := private.wa_caso_de(new.telefono, new.enviado_en, false);
  if v is null then return null; end if;
  update wa_casos set
    primera_resp_en = coalesce(primera_resp_en, new.enviado_en),
    primera_resp_autor = coalesce(primera_resp_autor, new.autor),
    primera_resp_por = case when primera_resp_en is null then new.enviado_por else primera_resp_por end,
    humano_primera_en = case when new.autor = 'asesor' then coalesce(humano_primera_en, new.enviado_en) else humano_primera_en end,
    humano_primera_por = case when new.autor = 'asesor' and humano_primera_en is null then new.enviado_por else humano_primera_por end,
    asesor_resp_en = case when new.autor = 'asesor' and revisado_en is not null and asesor_resp_en is null and new.enviado_por = asesor_id
                          and new.enviado_en >= revisado_en then new.enviado_en else asesor_resp_en end
  where id = v and new.enviado_en >= inicio;
  return null;
end $$;

-- 10) Calidad: agrega la tipificación a cada caso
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
           k.tip_motivo, k.tip_submotivo, k.tip_resultado, k.tip_perdida, k.tip_nota, k.tip_por, k.tip_en,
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
  ) x), '[]'::jsonb);
end $$;

revoke all on function private.wa_caso_actual(text) from public, anon, authenticated;
revoke all on function private.wa_tip_valida(text, text) from public, anon, authenticated;
revoke all on function public.wa_tip_sugerida(text) from public, anon;
revoke all on function public.wa_tip_info(text) from public, anon;
revoke all on function public.wa_tipificar(text, text, text) from public, anon;
revoke all on function public.wa_cerrar_caso(text, text, text, text, text, text, jsonb) from public, anon;
grant execute on function public.wa_tip_sugerida(text) to authenticated;
grant execute on function public.wa_tip_info(text) to authenticated;
grant execute on function public.wa_tipificar(text, text, text) to authenticated;
grant execute on function public.wa_cerrar_caso(text, text, text, text, text, text, jsonb) to authenticated;
