-- (30-dic-2026, Somar: aligerar la base) cobro_familia se llama cada vez que se abre un cliente en Gestión de cobro.
-- Para el administrador calculaba _fam_sugerencias (~0.45 s, recorre todos los clientes) solo para un conteo.
-- Ahora devuelve 0; las sugerencias se siguen viendo en la ficha del cliente.
create or replace function public.cobro_familia(p_clave text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare v_cid bigint; v_hor jsonb := _fam_horario(); hoy date := _cobro_hoy(); v_gest boolean; v_dias int;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  v_cid := _fam_cli_de_clave(p_clave);
  if v_cid is null then return jsonb_build_object('cliente_id', null, 'personas', '[]'::jsonb, 'sugerencias', 0, 'horario', v_hor); end if;
  v_dias := (_fam_estado(p_clave)->>'dias')::int;
  -- al aval solo se le gestiona después de gestionar al cliente (al menos una gestión en los últimos 30 días)
  v_gest := exists (select 1 from cobro_gestiones where clave = p_clave and resultado <> 'tercero' and creado_en > now() - interval '30 days');
  return jsonb_build_object('cliente_id', v_cid, 'horario', v_hor, 'dias', v_dias, 'gestionado', v_gest,
    'sugerencias', 0,
    'personas', (select coalesce(jsonb_agg(jsonb_build_object('tipo', p.tipo, 'vinculo_id', p.vinculo_id, 'ref_id', p.ref_id, 'cliente_id', p.cliente_id,
        'nombre', p.nombre, 'tel', p.tel, 'parentesco', p.parentesco, 'origen', p.origen, 'estado', p.estado, 'ultimo', u.x,
        'puede', p.tel is not null and not coalesce((u.x->>'no_contactar')::boolean, false) and coalesce((u.x->>'otra_vez')::date <= hoy, true) and (v_hor->>'ok')::boolean
                 and (p.tipo <> 'aval' or (v_gest and coalesce(v_dias, 0) > 0)),
        'razon', case when p.tel is null then 'Sin número'
                      when coalesce((u.x->>'no_contactar')::boolean, false) then 'Pidió no ser contactado'
                      when (u.x->>'otra_vez')::date > hoy then 'Otra vez desde el ' || to_char((u.x->>'otra_vez')::date, 'DD') || ' ' ||
                           (array['ene','feb','mar','abr','may','jun','jul','ago','sep','oct','nov','dic'])[extract(month from (u.x->>'otra_vez')::date)::int]
                      when not (v_hor->>'ok')::boolean then v_hor->>'txt'
                      when p.tipo = 'aval' and coalesce(v_dias, 0) <= 0 then 'El cliente no está atrasado'
                      when p.tipo = 'aval' and not v_gest then 'Primero gestione al cliente' end)
        order by p.tipo = 'aval', p.origen <> 'lazo', p.nombre), '[]'::jsonb)
      from _fam_personas(v_cid) p left join lateral (select _fam_ultimo(p.tel) x) u on true));
end $function$;
