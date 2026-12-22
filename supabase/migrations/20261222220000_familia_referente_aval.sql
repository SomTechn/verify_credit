-- (22-dic-2026, Somar) Árbol de Familia y referencias: también el referente y los clientes que refirió, en los dos perfiles.
-- El referente se resuelve igual que en la ficha (cliente_ficha_extra): primero por teléfono, si no por nombre.

create or replace function public._cl_referente_id(p_id bigint) returns bigint language plpgsql stable security definer set search_path to 'public' as $$
declare v_rt text; v_rn text; v_ref bigint;
begin
  select _cl_tel(referente_telefono), referente_nombre into v_rt, v_rn from clientes where id = p_id;
  if length(v_rt) = 8 then
    select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = v_rt or _cl_tel(telefono2) = v_rt) order by es_prueba, id limit 1;
  end if;
  if v_ref is null and nullif(trim(v_rn), '') is not null then
    select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
  end if;
  return v_ref;
end $$;

create or replace function public._fam_red(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare c clientes; v_ref bigint;
begin
  select * into c from clientes where id = p_id;
  v_ref := _cl_referente_id(p_id);
  return jsonb_build_object(
    'referente', (select jsonb_build_object('cliente_id', x.id, 'nombre', x.nombre, 'telefono', x.telefono, 'sexo', x.sexo,
                    'estado', _fam_estado(_cobro_clave_cli(x.id))) from clientes x where x.id = v_ref),
    'referidos', coalesce((select jsonb_agg(jsonb_build_object('cliente_id', x.id, 'nombre', x.nombre, 'telefono', x.telefono, 'sexo', x.sexo,
                    'estado', _fam_estado(_cobro_clave_cli(x.id))) order by x.nombre)
                  from clientes x
                 where x.id <> p_id and not coalesce(x.es_prueba, false)
                   and ((length(_cl_tel(x.referente_telefono)) = 8 and _cl_tel(x.referente_telefono) in (_cl_tel(c.telefono), _cl_tel(c.telefono2)))
                        or (nullif(trim(x.referente_nombre), '') is not null and _cl_norm(x.referente_nombre) = _cl_norm(c.nombre)))
                   and _cl_referente_id(x.id) = p_id), '[]'::jsonb));
end $$;

create or replace function public.cliente_familia(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare c clientes; v_tel text;
begin
  if not (_nuc_puede_ver() or _fam_puede_cli(p_id)) then raise exception 'Sin permiso'; end if;
  select * into c from clientes where id = p_id; if c.id is null then raise exception 'Cliente no encontrado'; end if;
  v_tel := _cl_tel(c.telefono);
  return jsonb_build_object(
    'sexo', c.sexo,
    'lazos', _fam_lazos(p_id),
    'sugerencias', _fam_sugerencias(p_id),
    'hoja', _fam_hoja(p_id),
    'ref_clientes', (select coalesce(jsonb_object_agg(r.id, x.id), '{}'::jsonb) from clientes_referencias r
                       join lateral (select id from clientes x where length(_cl_tel(r.celular)) = 8 and _cl_tel(x.telefono) = _cl_tel(r.celular) and x.id <> p_id and not coalesce(x.es_prueba, false) limit 1) x on true
                      where r.cliente_id = p_id)) || _fam_red(p_id);
end $$;

-- los ayudantes no se llaman directo desde la app
revoke all on function public._cl_referente_id(bigint) from public, anon, authenticated;
revoke all on function public._fam_red(bigint) from public, anon, authenticated;
revoke all on function public.cliente_familia(bigint) from public, anon;
grant execute on function public.cliente_familia(bigint) to authenticated;
