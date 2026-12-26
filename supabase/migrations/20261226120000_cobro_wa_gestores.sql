-- (25-dic-2026, Somar: "deberian meterse a la bandeja de whatsapp de cobro y ahi poder seleccionar que gestor quieren ver")
-- Lista de gestores con número de cobro para el selector de la bandeja (solo admin, gerencia y supervisor de cobros).
create or replace function public.cobro_wa_gestores()
 returns jsonb language sql stable security definer set search_path to 'public' as $$
  select coalesce((select jsonb_agg(jsonb_build_object('proyecto', n.proyecto, 'numero', n.numero, 'gestor', p.nombre)
                                    order by p.nombre nulls last, n.id)
                     from wa_numeros n left join perfiles p on p.id = n.gestor_id
                    where _cobro_wa_supervisa() and n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'), '[]')
$$;
grant execute on function public.cobro_wa_gestores() to authenticated;
