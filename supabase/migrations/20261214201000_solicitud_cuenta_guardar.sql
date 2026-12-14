-- Banco y cuenta del cliente desde la captura (pedido de Somar 14-dic-2026): el asesor la puede dejar puesta antes de
-- Completar datos (opcional). En Completar datos sigue siendo obligatoria si el desembolso es por transferencia.
create or replace function solicitud_cuenta_guardar(p_id bigint, p_cuenta text)
returns void language plpgsql security definer set search_path = public as $$
declare v_est text;
begin
  select estado into v_est from solicitudes where id = p_id;
  if v_est is null then raise exception 'Solicitud no encontrada'; end if;
  if not (coalesce(mi_rol(), '') in ('admin', 'analista') or (tiene_rol('asesor') and v_est in ('borrador', 'cola_analisis', 'en_analisis', 'aprobada'))) then
    raise exception 'No puede cambiar la cuenta de esta solicitud'; end if;
  if v_est not in ('borrador', 'cola_analisis', 'en_analisis', 'aprobada') and coalesce(mi_rol(), '') <> 'admin' then
    raise exception 'La cuenta se cambia antes de completar la solicitud'; end if;
  update solicitudes set cuenta_banco = nullif(trim(p_cuenta), ''), actualizado_en = now() where id = p_id;
end $$;
revoke all on function solicitud_cuenta_guardar(bigint, text) from public, anon;
grant execute on function solicitud_cuenta_guardar(bigint, text) to authenticated;
