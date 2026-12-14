-- Refinanciamientos y reingresos (pedido de Somar 14-dic-2026): de análisis pasan DIRECTO a desembolso por transferencia solo si
-- tenían el análisis de Refinanciar vigente (completo, «Aplica», sin bloqueo, dentro de refi_vigencia_dias) y no se cambió nada:
-- el analista confirmó con ese análisis (p_analisis.confirma_refi), el monto no pasa del límite del análisis y el cliente no
-- cambió de domicilio ni de trabajo. En cualquier otro caso regresan al asesor para «Completar con el cliente».
create or replace function _refi_vigente(p_nombre text, p_monto numeric)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from refi_clientes g
    where g.clave = _rf_key(p_nombre) and g.aplica = 'si' and not coalesce(g.bloqueado, false)
      and coalesce((g.analisis->'res'->>'completo')::boolean, false)
      and (g.analisis->'res'->>'en') is not null
      and ((g.analisis->'res'->>'en')::timestamptz at time zone 'America/Tegucigalpa')::date
          + coalesce((select valor from parametros where clave = 'refi_vigencia_dias'), 30)::int >= (now() at time zone 'America/Tegucigalpa')::date
      and coalesce(p_monto, 0) <= coalesce(g.limite, (g.analisis->'res'->>'monto')::numeric, 0))
$$;

do $mig$
declare src text; viejo text := 'if coalesce(v_pm,0) > 0 and v_pm <= p_monto and length(trim(coalesce(s.propuesta->>''cuenta'',''''))) > 0 then';
begin
  select prosrc into src from pg_proc where proname = 'dictaminar';
  if src !~ 'confirma_refi' then
    if position(viejo in src) = 0 then raise exception 'No se encontró la condición de lo acordado en dictaminar'; end if;
    src := replace(src, viejo,
      'if coalesce(v_pm,0) > 0 and v_pm <= p_monto and length(trim(coalesce(s.propuesta->>''cuenta'',''''))) > 0' || chr(10) ||
      '       and not coalesce((s.propuesta->>''act_domicilio'')::boolean, false) and not coalesce((s.propuesta->>''act_trabajo'')::boolean, false)' || chr(10) ||
      '       and coalesce((p_analisis->>''confirma_refi'')::boolean, false) and _refi_vigente(s.nombre_cliente, p_monto) then');
    execute format('create or replace function dictaminar(%s) returns void language plpgsql security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = 'dictaminar'), src);
  end if;
end $mig$;
