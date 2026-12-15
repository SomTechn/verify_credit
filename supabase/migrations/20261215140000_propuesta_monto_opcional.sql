-- 15-dic-2026: lo acordado con el cliente sin monto ni plazo cuando el cliente aún no tiene análisis vigente en Refinanciar.
-- El monto y el plazo son opcionales; si se manda uno, se valida. La cuenta sigue siendo obligatoria.
create or replace function public.guardar_propuesta(p_id bigint, p_propuesta jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare s solicitudes; m numeric; pl int; cta text;
begin
  if not tiene_rol('asesor') then raise exception 'Sin permiso'; end if;
  s := _bloquear(p_id);
  if s.estado <> 'borrador' then raise exception 'La propuesta solo se puede cambiar en borrador'; end if;
  if s.tipo not in ('refinanciamiento','reingreso') then raise exception 'La propuesta es solo para refinanciamientos y reingresos'; end if;
  if p_propuesta is null then
    update solicitudes set propuesta = null where id = p_id;
    return;
  end if;
  m := nullif(p_propuesta->>'monto','')::numeric;
  pl := nullif(p_propuesta->>'plazo','')::int;
  cta := trim(coalesce(p_propuesta->>'cuenta',''));
  if m is not null and m <= 0 then raise exception 'Indique el monto que toma el cliente'; end if;
  if pl is not null and (pl < 1 or pl > 36) then raise exception 'Indique el plazo que eligió el cliente'; end if;
  if (m is null) <> (pl is null) then raise exception 'Indique el monto y el plazo juntos'; end if;
  if length(regexp_replace(cta, '\D', '', 'g')) < 6 then raise exception 'Indique el banco y el número de cuenta para la transferencia'; end if;
  update solicitudes set propuesta = jsonb_build_object(
      'monto', m, 'plazo', pl, 'cuenta', cta,
      'act_domicilio', coalesce((p_propuesta->>'act_domicilio')::boolean, false),
      'act_trabajo', coalesce((p_propuesta->>'act_trabajo')::boolean, false),
      'en', now(), 'por', auth.uid())
  where id = p_id;
end $$;
