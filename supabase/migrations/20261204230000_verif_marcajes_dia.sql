-- Recorrido de verificadores (4-dic-2026): marcajes de Mi Planilla del día con GPS (entrada, almuerzo, salida) de los
-- verificadores, para ponerlos en el mapa y calcular los kilómetros por carretera. Solo administrador.
create or replace function public.verif_marcajes_dia(p_fecha date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if coalesce(mi_rol(), '') <> 'admin' then raise exception 'Solo el administrador'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('u', e.user_id, 'tipo', m.tipo, 'en', m.marcado_en, 'lat', m.lat, 'lng', m.lng, 'prec', m.precision_m)
            order by m.marcado_en), '[]'::jsonb)
    from pl_marcajes m join pl_empleados e on e.id = m.empleado_id join perfiles p on p.id = e.user_id
    where m.fecha = p_fecha and p.rol = 'verificador' and not coalesce(m.anulado, false) and coalesce(m.estado, '') <> 'rechazado'
      and m.tipo in ('entrada', 'almuerzo_inicio', 'almuerzo_fin', 'salida'));
end $$;
revoke all on function public.verif_marcajes_dia(date) from public, anon;
grant execute on function public.verif_marcajes_dia(date) to authenticated;
