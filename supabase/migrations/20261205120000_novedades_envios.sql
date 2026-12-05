-- Novedades: el administrador ve todas y decide cuáles enviar a los demás roles.
create table if not exists public.novedades_envios (
  clave text primary key,
  titulo text,
  roles text[] not null default '{}',
  enviado_en timestamptz not null default now(),
  enviado_por uuid references auth.users(id)
);
alter table public.novedades_envios enable row level security;
drop policy if exists novedades_envios_sel on public.novedades_envios;
create policy novedades_envios_sel on public.novedades_envios for select to authenticated using (true);

create or replace function public.novedad_enviar(p_clave text, p_titulo text, p_roles text[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare r text[];
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede enviar novedades'; end if;
  if nullif(trim(p_clave), '') is null then raise exception 'Novedad no válida'; end if;
  select coalesce(array_agg(distinct x), '{}') into r from unnest(coalesce(p_roles, '{}')) x
   where x in ('asesor', 'analista', 'verificador', 'gestor');
  if cardinality(r) = 0 then
    delete from novedades_envios where clave = p_clave;
    return null;
  end if;
  insert into novedades_envios (clave, titulo, roles, enviado_en, enviado_por) values (p_clave, p_titulo, r, now(), auth.uid())
  on conflict (clave) do update set titulo = excluded.titulo, roles = excluded.roles, enviado_en = now(), enviado_por = auth.uid();
  return (select to_jsonb(e) from novedades_envios e where clave = p_clave);
end $$;
revoke all on function public.novedad_enviar(text, text, text[]) from public, anon;
grant execute on function public.novedad_enviar(text, text, text[]) to authenticated;
