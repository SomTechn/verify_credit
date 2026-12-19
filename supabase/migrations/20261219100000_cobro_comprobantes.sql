-- Pagos por postear (19-dic-2026, pedido de Somar):
--   "En la bandeja de WhatsApp del gestor de cobro me gustaría que el bot identifique cuando el cliente mande el comprobante de pago
--    y se los deje en una sección pagos por postear, identificando nombre del cliente que envió el comprobante, fecha, banco, monto,
--    depositante o referencia."
-- Solo para los números de cobro (canal 'cobro' de wa_mensajes, migración 20261218150000). En el número de créditos un
-- "comprobante de pago" es el de planilla del cliente nuevo, por eso ahí no se lee nada.
-- La foto la lee la función wa-webhook con IA al guardarla (wa_comprobante_registrar, solo con la llave de servicio).
-- El gestor la ve en Cobro → Pagos por postear: "Postear" abre "Ya pagó" con la foto, el banco y el monto; "No es pago" la descarta.
-- Requiere 20261218150000_cobro_numero_propio.sql (columnas canal y proyecto de wa_mensajes).

create table if not exists cobro_comprobantes (
  id bigint generated always as identity primary key,
  mensaje_id bigint not null unique references wa_mensajes(id) on delete cascade,
  telefono text not null,
  proyecto text,
  gestor_id uuid references perfiles(id),        -- dueño del número de cobro (null = número de admin)
  clave text,                                    -- cliente de cobro (null si el teléfono no es de un cliente en mora)
  nombre text,
  cartera_id smallint,
  banco text,
  fecha date,
  monto numeric(12,2),
  depositante text,
  referencia text,
  notas text,                                    -- lo que la IA no pudo leer o le pareció raro
  duplicado_de bigint references cobro_comprobantes(id) on delete set null,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'posteado', 'descartado')),
  motivo text,
  cerrado_por uuid references perfiles(id),
  cerrado_en timestamptz,
  creado_en timestamptz not null default now()
);
create index if not exists cobro_comprobantes_pend on cobro_comprobantes (estado, creado_en desc);
create index if not exists cobro_comprobantes_ref on cobro_comprobantes (referencia) where referencia is not null;

alter table cobro_comprobantes enable row level security;
drop policy if exists cobro_comp_leer on cobro_comprobantes;
create policy cobro_comp_leer on cobro_comprobantes for select to authenticated
  using (_cobro_todo() or gestor_id = auth.uid());
revoke insert, update, delete on cobro_comprobantes from anon, authenticated;

-- La llama wa-webhook (llave de servicio) después de leer la foto o el PDF con IA
create or replace function wa_comprobante_registrar(p_mensaje bigint, p_banco text, p_fecha date, p_monto numeric,
  p_depositante text, p_referencia text, p_notas text)
returns bigint language plpgsql security definer set search_path = public as $function$
declare m record; v_gestor uuid; v_clave text; v_nombre text; v_cart smallint; v_dup bigint; v_id bigint;
begin
  select id, telefono, proyecto, canal, autor into m from wa_mensajes where id = p_mensaje;
  if m.id is null or m.canal <> 'cobro' or m.autor <> 'cliente' then return null; end if;
  select gestor_id into v_gestor from wa_numeros where proyecto = m.proyecto and activo and uso in ('cobro', 'admin')
   order by (gestor_id is null) limit 1;
  -- El cliente de cobro con ese teléfono (si hay varios, el que tiene más cuotas en el reporte de hoy)
  select q.clave, min(q.nombre), mode() within group (order by q.cartera_id) into v_clave, v_nombre, v_cart
    from cobro_q_actual q where q.clave in (select _cobro_claves_tel(m.telefono))
   group by q.clave order by count(*) desc limit 1;
  if v_nombre is null then
    select nullif(trim(nombre), '') into v_nombre from wa_conversaciones where telefono = m.telefono limit 1;
  end if;
  -- Mismo comprobante enviado otra vez: misma referencia y monto
  if nullif(trim(p_referencia), '') is not null then
    select id into v_dup from cobro_comprobantes
     where referencia = trim(p_referencia) and monto is not distinct from p_monto and estado <> 'descartado'
     order by id limit 1;
  end if;
  insert into cobro_comprobantes (mensaje_id, telefono, proyecto, gestor_id, clave, nombre, cartera_id, banco, fecha, monto,
                                  depositante, referencia, notas, duplicado_de)
  values (m.id, m.telefono, m.proyecto, v_gestor, v_clave, v_nombre, v_cart, nullif(trim(p_banco), ''), p_fecha,
          case when p_monto > 0 then round(p_monto, 2) end, nullif(trim(p_depositante), ''), nullif(trim(p_referencia), ''),
          nullif(trim(p_notas), ''), v_dup)
  on conflict (mensaje_id) do nothing
  returning id into v_id;
  return v_id;
end $function$;
revoke all on function wa_comprobante_registrar(bigint, text, date, numeric, text, text, text) from public, anon, authenticated;
grant execute on function wa_comprobante_registrar(bigint, text, date, numeric, text, text, text) to service_role;

-- Lista para Cobro: los pendientes y los cerrados de los últimos 7 días
create or replace function cobro_comprobantes_lista()
returns jsonb language sql stable security definer set search_path = public as $function$
  select coalesce(jsonb_agg(x order by x.pend desc, x.recibido desc), '[]') from (
    select c.id, c.mensaje_id, c.clave, c.nombre, c.cartera_id, c.banco, c.fecha, c.monto, c.depositante, c.referencia, c.notas,
           c.duplicado_de, c.estado, c.motivo, c.cerrado_en, p.nombre cerrado_nombre, c.gestor_id,
           right(c.telefono, 8) tel, m.media_path, m.media_mime, m.enviado_en recibido, c.estado = 'pendiente' pend
      from cobro_comprobantes c join wa_mensajes m on m.id = c.mensaje_id left join perfiles p on p.id = c.cerrado_por
     where (_cobro_todo() or c.gestor_id = auth.uid())
       and (c.estado = 'pendiente' or c.cerrado_en > now() - interval '7 days')
     limit 300) x
$function$;
revoke all on function cobro_comprobantes_lista() from public, anon;
grant execute on function cobro_comprobantes_lista() to authenticated;

-- Postear (después de guardar "Ya pagó") o descartar ("No es pago"); también se puede volver a pendiente
create or replace function cobro_comprobante_cerrar(p_id bigint, p_estado text, p_motivo text default null)
returns void language plpgsql security definer set search_path = public as $function$
begin
  if p_estado not in ('pendiente', 'posteado', 'descartado') then raise exception 'Estado no válido'; end if;
  update cobro_comprobantes set estado = p_estado, motivo = nullif(trim(p_motivo), ''),
         cerrado_por = case when p_estado = 'pendiente' then null else auth.uid() end,
         cerrado_en = case when p_estado = 'pendiente' then null else now() end
   where id = p_id and (_cobro_todo() or gestor_id = auth.uid());
  if not found then raise exception 'Ese comprobante no es de su número de cobro'; end if;
end $function$;
revoke all on function cobro_comprobante_cerrar(bigint, text, text) from public, anon;
grant execute on function cobro_comprobante_cerrar(bigint, text, text) to authenticated;
