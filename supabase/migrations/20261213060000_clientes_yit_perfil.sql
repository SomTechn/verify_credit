-- Fase 4 (piloto): campos del perfil de crédito de YIT en la ficha del cliente
alter table public.clientes
  add column if not exists cartera_id smallint references public.carteras(id),
  add column if not exists nota_credito text,
  add column if not exists nota_contacto text,
  add column if not exists tipo_cliente text,
  add column if not exists estado_credito text,
  add column if not exists privado boolean,
  add column if not exists yit_id integer,
  add column if not exists yit_registrado_en timestamptz,
  add column if not exists yit_copiado_en timestamptz;

alter table public.clientes_domicilios
  add column if not exists salario numeric(12,2),
  add column if not exists prestaciones boolean,
  add column if not exists tipo_vivienda text;

-- Valores de antes de cada copia desde YIT, para poder deshacerla
create table if not exists public.yit_copia_antes (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  tabla text not null,
  datos jsonb,
  en timestamptz not null default now()
);
alter table public.yit_copia_antes enable row level security;
revoke all on public.yit_copia_antes from anon, authenticated;

-- La cartera guardada en el perfil del cliente va después de la de su préstamo activo
create or replace function public.cliente_ficha_extra(p_id bigint)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare v_rt text; v_rn text; v_ref bigint; v_dni text; v_nom text; v_cid smallint; v_de text; v_act jsonb;
begin
if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
select referente_telefono, referente_nombre, regexp_replace(coalesce(dni, ''), '\D', '', 'g'), nombre
into v_rt, v_rn, v_dni, v_nom from clientes where id = p_id;
if length(_cl_tel(v_rt)) = 8 then
select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = _cl_tel(v_rt) or _cl_tel(telefono2) = _cl_tel(v_rt)) order by es_prueba, id limit 1;
end if;
if v_ref is null and nullif(trim(v_rn), '') is not null then
select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
end if;
select cartera_id into v_cid from prestamos where cliente_id = p_id and origen = 'propio' and estado = 'activo' and cartera_id is not null
order by fecha_desembolso desc, id desc limit 1;
if v_cid is not null then v_de := 'Préstamo de VerifiCrédito'; end if;
if v_cid is null then
select cartera_id into v_cid from clientes where id = p_id;
if v_cid is not null then v_de := 'Perfil del cliente'; end if;
end if;
if v_cid is null then
v_cid := cartera_sugerida(v_nom);
if v_cid is not null then v_de := 'Lista de préstamos'; end if;
end if;
if v_cid is null then
v_act := _cli_actual(nullif(v_dni, ''), v_nom);
v_cid := _cartera_por_nombre(v_act->>'cartera');
if v_cid is not null then v_de := 'YIT'; end if;
end if;
if v_cid is null and length(v_dni) = 13 then
select cartera_id into v_cid from solicitudes where regexp_replace(coalesce(dni, ''), '\D', '', 'g') = v_dni and cartera_id is not null order by creado_en desc limit 1;
if v_cid is not null then v_de := 'Última solicitud'; end if;
end if;
return jsonb_build_object(
'referente_cliente_id', v_ref,
'cartera', case when v_cid is not null then jsonb_build_object('id', v_cid, 'nombre', (select nombre from carteras where id = v_cid), 'de', v_de)
when v_act->>'cartera' is not null then jsonb_build_object('id', null, 'nombre', btrim(v_act->>'cartera'), 'de', 'YIT') end,
'cartera_editable', exists (select 1 from prestamos where cliente_id = p_id and origen = 'propio' and estado = 'activo') and tiene_rol('asesor', 'analista'),
'cartera_cambios', (select coalesce(jsonb_agg(jsonb_build_object('en', h.en, 'antes', (select nombre from carteras where id = h.antes),
'despues', (select nombre from carteras where id = h.despues), 'por', (select nombre from perfiles where id = h.por)) order by h.en desc), '[]')
from (select * from prestamos_cartera_historial where cliente_id = p_id order by en desc limit 10) h),
'abonos', (select coalesce(jsonb_object_agg(a.id::text, jsonb_build_object(
'creado_en', a.creado_en, 'conciliado_en', a.conciliado_en, 'cancelacion', a.cancelacion,
'por', (select nombre from perfiles where id = a.creado_por),
'editado_por', (select nombre from perfiles where id = a.editado_por),
'anulado_por', (select nombre from perfiles where id = a.anulado_por),
'conciliado_por', (select nombre from perfiles where id = a.conciliado_por),
'detalle', (select coalesce(jsonb_agg(jsonb_build_object(
'cuota', g.cuota_numero, 'fecha_cuota', (select q.fecha from prestamos_cuotas q where q.prestamo_id = a.prestamo_id and q.numero = g.cuota_numero),
'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
) order by g.cuota_numero nulls last, g.id), '[]') from prestamos_pagos g where g.abono_id = a.id)
)), '{}') from prestamos_abonos a join prestamos pr on pr.id = a.prestamo_id where pr.cliente_id = p_id)
);
end $function$;
