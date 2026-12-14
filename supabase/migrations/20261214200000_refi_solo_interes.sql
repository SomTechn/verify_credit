-- Refinanciamientos (pedido de Somar 14-dic-2026): se puede elegir la modalidad Solo interés (plan_pago = 'solo_interes').
-- El préstamo que se crea al desembolsar queda en modalidad solo_interes (cuota de solo intereses, el capital al final);
-- todo lo demás sigue como Insoluto. Se ajusta _presta_desde_solicitud sobre su texto actual.
do $mig$
declare src text;
begin
  select prosrc into src from pg_proc where proname = '_presta_desde_solicitud';
  if src !~ 'v_mod' then
    src := replace(src, 'v_cap numeric; v_int numeric; v_cdi numeric;', 'v_cap numeric; v_int numeric; v_cdi numeric; v_mod text;');
    src := replace(src, 'p := _presta_plan_sol(s, v_fecha);',
      'p := _presta_plan_sol(s, v_fecha);' || chr(10) || '  v_mod := case when s.tipo = ''refinanciamiento'' and s.plan_pago = ''solo_interes'' then ''solo_interes'' else ''insoluto'' end;');
    src := replace(src, 'values (v_cli, s.id, ''insoluto'', v_frec,', 'values (v_cli, s.id, v_mod, v_frec,');
    src := replace(src, '''. Insoluto '' || v_frec', '''. '' || case when v_mod = ''solo_interes'' then ''Solo interés '' else ''Insoluto '' end || v_frec');
    if src !~ 'values \(v_cli, s.id, v_mod' then raise exception 'No se pudo ajustar _presta_desde_solicitud'; end if;
    execute format('create or replace function _presta_desde_solicitud(p_sid bigint) returns jsonb language plpgsql security definer set search_path = public as %L', src);
  end if;
end $mig$;
