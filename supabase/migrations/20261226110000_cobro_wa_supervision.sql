-- (25-dic-2026, Somar: "el admin, gerencia y supervisor de cobro deben poder ver las bandejas de todos los gestores")
-- Supervisión de WhatsApp de cobro: admin, gerencia (roles_extra gerente) y supervisor de cobros (roles_extra sup_cobros)
-- ven los chats de todos los números de cobro (bandeja y chat de la ficha) y, si escriben, sale del número del gestor
-- de la cartera del cliente. Nunca el número de crédito.
create or replace function public._cobro_wa_supervisa()
 returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo
                  and (rol = 'admin' or coalesce(roles_extra, '{}') && array['gerente', 'sup_cobros']))
$$;

create or replace function public._wa_cobro_proys()
 returns setof text language sql stable security definer set search_path to 'public' as $$
  select proyecto from wa_numeros where activo and uso = 'cobro' and gestor_id = auth.uid() and _wa_canal(proyecto) = 'cobro'
  union
  select n.proyecto from wa_numeros n where _cobro_wa_supervisa() and n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'
$$;

create or replace function public.cobro_wa_numero()
 returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(
    (select numero from wa_numeros where activo and uso = 'cobro' and gestor_id = auth.uid() and _wa_canal(proyecto) = 'cobro' limit 1),
    (select string_agg(coalesce(n.numero, 'sin número'), ', ' order by n.id) from wa_numeros n
     where _cobro_wa_supervisa() and n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'))
$$;

create or replace function public.cobro_wa_proyecto_envio(p_clave text)
 returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(cobro_wa_proyecto(),
    (select n.proyecto from wa_numeros n join perfiles g on g.id = n.gestor_id and g.activo
      where _cobro_wa_supervisa() and n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'
        and _cobro_cartera_cliente(p_clave) = any(coalesce(g.carteras, '{}'))
      order by n.id limit 1))
$$;
