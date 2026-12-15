-- Asistente de crédito (pedido de Somar 14-dic-2026, aplicado el 15-dic): Posteo e Históricos (coincidencias del número en WhatsApp)
drop policy if exists posteos_sel on public.posteos;
create policy posteos_sel on public.posteos for select using (public.mi_rol() in ('admin', 'asistente'));

create or replace function public.posteo_marcar(p_id bigint, p_paso text, p_hecho boolean default true, p_banco text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if coalesce(mi_rol(), '') not in ('admin', 'asistente') then raise exception 'Solo el administrador o la asistente de crédito'; end if;
  return _posteo_guardar(p_id, case when p_paso is null then '{}'::text[] else array[p_paso] end, p_hecho, p_banco, null);
end $$;

-- hist_buscar: misma función, se agrega el rol asistente al permiso
do $$
declare src text;
begin
  select prosrc into src from pg_proc where proname = 'hist_buscar' and pronamespace = 'public'::regnamespace;
  if position($q$not in ('admin', 'analista', 'asesor')$q$ in src) = 0 then raise exception 'hist_buscar cambió: revisar a mano'; end if;
  src := replace(src, $q$not in ('admin', 'analista', 'asesor')$q$, $q$not in ('admin', 'analista', 'asesor', 'asistente')$q$);
  execute format($f$create or replace function public.hist_buscar(p_dni text, p_nombre text, p_tels jsonb default '[]'::jsonb)
    returns jsonb language plpgsql stable security definer set search_path = public as %L$f$, src);
end $$;
