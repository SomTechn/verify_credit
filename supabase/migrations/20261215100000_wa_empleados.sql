-- Números de empleados en WhatsApp (pedido de Somar 15-dic-2026):
-- salen con su nombre y no cuentan en el proceso (sin casos, seguimientos, cierres automáticos ni estadísticas de calidad).
create table if not exists public.wa_empleados (
  tel8 text primary key check (tel8 ~ '^[0-9]{8}$'),
  telefono text,
  nombre text not null check (length(trim(nombre)) > 0),
  nota text,
  creado_por uuid references public.perfiles(id) on delete set null default auth.uid(),
  creado_en timestamptz not null default now()
);
alter table public.wa_empleados enable row level security;
drop policy if exists wa_emp_leer on public.wa_empleados;
create policy wa_emp_leer on public.wa_empleados for select to authenticated using (puede_ver_whatsapp() or (select mi_rol()) = 'admin');
drop policy if exists wa_emp_admin on public.wa_empleados;
create policy wa_emp_admin on public.wa_empleados for all to authenticated using ((select mi_rol()) = 'admin') with check ((select mi_rol()) = 'admin');

create or replace function private.wa_es_empleado(p_tel text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.wa_empleados where tel8 = right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8));
$$;

alter table public.wa_casos drop constraint if exists wa_casos_cierre_check;
alter table public.wa_casos add constraint wa_casos_cierre_check check (cierre = any (array['solicitud','no_aplica','sin_respuesta','cerrado','empleado']));

-- Al registrar un número: su caso abierto se cierra sin contar y no se manda a la evaluación con IA
create or replace function private.wa_empleado_alta() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update wa_casos set cerrado_en = now(), cierre = 'empleado', fuera_stats = true,
         seg_en = null, seg_n = 0, seg_cierre_en = null, seg_manual = false,
         ia_intentos = greatest(coalesce(ia_intentos, 0), 3), ia_error = coalesce(ia_error, 'Número de empleado')
   where right(regexp_replace(telefono, '\D', '', 'g'), 8) = new.tel8 and (cerrado_en is null or ia_en is null);
  return null;
end $$;
drop trigger if exists wa_empleado_alta on public.wa_empleados;
create trigger wa_empleado_alta after insert on public.wa_empleados for each row execute function private.wa_empleado_alta();

-- Los mensajes de un empleado no abren ni mueven casos (sin seguimientos ni cierre automático)
create or replace function private.wa_caso_de(p_tel text, p_en timestamp with time zone, p_crear boolean) returns bigint
language plpgsql security definer set search_path = public as $$
declare c wa_casos; pr jsonb;
begin
  if private.wa_es_empleado(p_tel) then return null; end if;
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

create or replace function private.wa_caso_actual(p_tel text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint; c wa_conversaciones;
begin
  if private.wa_es_empleado(p_tel) then raise exception 'Es un número de empleado: no se gestiona como caso'; end if;
  select id into v from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v is not null then return v; end if;
  select * into c from wa_conversaciones where telefono = p_tel;
  if c.telefono is null then return null; end if;
  insert into wa_casos (telefono, inicio, ultimo_cliente_en, fuera_horario)
  values (p_tel, coalesce(c.creado_en, now()), c.ultimo_en, not public.es_hora_laboral(coalesce(c.creado_en, now())))
  returning id into v;
  return v;
end $$;

-- Calidad de la atención: sin los números de empleados (también sus casos de antes)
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
       and coalesce(k.cierre, '') <> 'empleado'
       and not private.wa_es_empleado(k.telefono)
  ) x), '[]'::jsonb);
end $$;
