-- El aviso de meta del día sumaba los cambios de modalidad (monto - saldo de capital). Ya no los cuenta.
create or replace function private.meta_check() returns trigger
language plpgsql security definer set search_path = public as $function$
declare d date; w int; m numeric; c numeric; sec text;
begin
  if new.estado <> 'desembolsada' or old.estado = 'desembolsada' or coalesce(new.importado, false)
     or new.tipo = 'cambio_modalidad' then return null; end if;
  d := dia_colocacion(new);
  if d <> (now() at time zone 'America/Tegucigalpa')::date or exists (select 1 from celebraciones where dia = d) then return null; end if;
  w := extract(dow from d);
  if w = 0 or exists (select 1 from feriados where fecha = d) then return null; end if;
  m := coalesce((select valor::numeric from parametros where clave = case when w = 6 then 'meta_diaria_sab' else 'meta_diaria_lv' end),
                case when w = 6 then 20000 else 40000 end);
  if m <= 0 then return null; end if;
  select coalesce(sum(coalesce(capital_colocado_hist,
           case when tipo = 'nuevo' then coalesce(nullif(monto_solicitado, 0), monto_aprobado, 0)
                else greatest(0, coalesce(nullif(monto_solicitado, 0), monto_aprobado, 0) - coalesce(saldo_capital, 0)) end)), 0)
    into c from solicitudes s
   where estado = 'desembolsada' and tipo <> 'cambio_modalidad' and dia_colocacion(s) = d;
  if c < m then return null; end if;
  insert into celebraciones (dia, monto, meta) values (d, c, m) on conflict (dia) do nothing;
  if not found then return null; end if;
  select v into sec from private.push_config where k = 'secreto';
  perform net.http_post(
    url := 'https://edmvfqelxsxevpmxgbav.supabase.co/functions/v1/push',
    body := jsonb_build_object('tabla', 'meta', 'dia', d, 'monto', c, 'meta', m),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-vc-secreto', sec),
    timeout_milliseconds := 10000);
  return null;
exception when others then
  return null;
end $function$;
