-- _cl_fecha: una fecha mal escrita en los históricos (ej. "1995-11-58") devuelve null en vez de fallar
create or replace function _cl_fecha(t text) returns date language plpgsql immutable as $$
begin
  if t ~ '^\d{4}-\d{2}-\d{2}' then return left(t, 10)::date; end if;
  return null;
exception when others then return null;
end $$;
