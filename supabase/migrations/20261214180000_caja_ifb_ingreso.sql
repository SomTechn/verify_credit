-- Caja (pedido de Somar 14-dic-2026): en los traslados entre bancos, "Traslado de fondos entre bancos" (TFB) es solo para el egreso
-- y "Ingreso de fondos entre bancos" (IFB) para el ingreso. Vale para traslados manuales y para el traslado automático del desembolso.
create or replace function _cj_doc_traslado_banco()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.documento in ('TFB', 'IFB') then
    new.documento := case when new.tipo = 'egreso' then 'TFB' else 'IFB' end;
  end if;
  return new;
end $$;

drop trigger if exists cj_doc_traslado_banco on cj_movimientos;
create trigger cj_doc_traslado_banco before insert or update of documento, tipo on cj_movimientos
  for each row execute function _cj_doc_traslado_banco();

-- Corrige los movimientos ya registrados (ingresos con TFB)
update cj_movimientos set documento = 'IFB' where documento = 'TFB' and tipo = 'ingreso';
update cj_movimientos set documento = 'TFB' where documento = 'IFB' and tipo = 'egreso';
