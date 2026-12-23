-- Gestión de cobro más simple (23-dic-2026, Somar): la tarjeta del cliente muestra foto, código, antigüedad,
-- trabajo y si el crédito está bloqueado o vetado ("la tarjeta donde va el nombre del cliente aparezca en rojo").

-- La foto de perfil se ve en la gestión aunque el gestor aún no tenga número de WhatsApp (antes la exigía)
create or replace function public._cobro_foto_ok(p_cliente text)
 returns boolean language sql stable security definer set search_path to 'public'
as $$
  select p_cliente ~ '^\d+$' and coalesce(_cobro_puede_cliente(_cobro_clave_cli(p_cliente::bigint)), false)
$$;

create or replace function public.cobro_cliente_ficha(p_clave text)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v clientes%rowtype; v_yit date; v_vc date; v_cb date; v_desde date; v_fuente text; t record; v_canc numeric; v_hoy date := (now() at time zone 'America/Tegucigalpa')::date;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  select * into v from clientes c
   where coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = p_clave
   order by (c.foto_path is not null) desc, c.id limit 1;
  if v.id is null then return null; end if;
  -- Antigüedad: desde el primer préstamo (YIT o VerifyCredit); si no hay, el préstamo más viejo de la lista de YIT (aproximado)
  v_yit := v.yit_primer_prestamo;
  select min(fecha_desembolso) into v_vc from prestamos where cliente_id = v.id;
  select min(p.fecha) into v_cb from cobro_prestamos p where p.clave = p_clave and p.carga_id = (select max(id) from cobro_cargas);
  v_desde := least(v_yit, v_vc);
  if v_desde is not null then v_fuente := 'prestamo';
  elsif v_cb is not null then v_desde := v_cb; v_fuente := 'aprox';
  else v_desde := coalesce(least(v.yit_registrado_en, v.creado_en), v.creado_en)::date; v_fuente := 'registro'; end if;
  select d.empresa, d.ciudad, d.colonia into t from clientes_domicilios d
   where d.cliente_id = v.id and d.tipo = 'trabajo' and d.vigente order by d.creado_en desc limit 1;
  -- Cancelación total a hoy de los préstamos propios de VerifyCredit (mismo cálculo que «Cancelación total» al registrar un pago)
  select round(sum(l.capital + l.interes + l.mora), 2) into v_canc
    from prestamos pr cross join lateral _presta_liquidar(pr.id, v_hoy) l
   where pr.origen = 'propio' and pr.estado = 'activo' and pr.id in (select prestamo_id from cobro_vc_p where clave = p_clave and prestamo_id is not null);
  return jsonb_build_object(
    'id', v.id,
    'codigo', case when v.yit_id is not null then lpad(v.yit_id::text, 4, '0') else 'CL-' || lpad(v.id::text, 5, '0') end,
    'foto', v.foto_path, 'estado', v.estado_credito, 'nota', v.nota_credito,
    'desde', v_desde, 'desde_fuente', v_fuente,
    'empresa', nullif(trim(coalesce(t.empresa, '')), ''), 'ciudad', nullif(trim(coalesce(t.ciudad, '')), ''),
    'cancel_vc', v_canc);
end $$;
revoke all on function public.cobro_cliente_ficha(text) from public, anon;
grant execute on function public.cobro_cliente_ficha(text) to authenticated;
