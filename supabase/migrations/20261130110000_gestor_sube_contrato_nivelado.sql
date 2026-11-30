-- El gestor de cobro sube el contrato firmado del nivelado: evidencias/niv/<id del préstamo>/contrato-firmado-*.jpg, solo de clientes de su cartera
-- (la política anterior evid_ins_contrato exige mi_rol(), que no incluye a los gestores)
create or replace function _niv_puede_ruta(p_name text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare f text[] := storage.foldername(p_name); p niv_prestamos;
begin
  if not _soy_gestor() then return false; end if;
  if f[1] is distinct from 'niv' or coalesce(f[2], '') !~ '^[0-9]+$' or length(f[2]) > 15 then return false; end if;
  if storage.filename(p_name) not like 'contrato-firmado-%' then return false; end if;
  select * into p from niv_prestamos where id = f[2]::bigint;
  return p.id is not null and _niv_puede(p);
end $$;
revoke execute on function _niv_puede_ruta(text) from public, anon;
grant execute on function _niv_puede_ruta(text) to authenticated;

create policy evid_ins_contrato_gestor on storage.objects for insert to authenticated
  with check (bucket_id = 'evidencias' and _niv_puede_ruta(name));
create policy evid_sel_contrato_gestor on storage.objects for select to authenticated
  using (bucket_id = 'evidencias' and _niv_puede_ruta(name));
