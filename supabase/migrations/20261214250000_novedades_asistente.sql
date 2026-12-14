-- Novedades: el admin también puede enviarlas a la asistente de crédito
create or replace function public.novedad_enviar(p_clave text, p_titulo text, p_roles text[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare r text[];
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede enviar novedades'; end if;
  if nullif(trim(p_clave), '') is null then raise exception 'Novedad no válida'; end if;
  select coalesce(array_agg(distinct x), '{}') into r from unnest(coalesce(p_roles, '{}')) x
   where x in ('asesor', 'analista', 'verificador', 'gestor', 'asistente');
  if cardinality(r) = 0 then
    delete from novedades_envios where clave = p_clave;
    return null;
  end if;
  insert into novedades_envios (clave, titulo, roles, enviado_en, enviado_por) values (p_clave, p_titulo, r, now(), auth.uid())
  on conflict (clave) do update set titulo = excluded.titulo, roles = excluded.roles, enviado_en = now(), enviado_por = auth.uid();
  return (select to_jsonb(e) from novedades_envios e where clave = p_clave);
end $$;
