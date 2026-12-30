-- Estadísticas del flujo de mensajes de WhatsApp por hora y por día (pedido de Somar 30-dic-2026).
-- Se calcula en la base con una sola lectura agregada y solo cuando alguien abre la vista (sin refrescos automáticos),
-- para no sumar carga en hora pico (ver la caída del 29-dic por falta de procesador).
--   · Créditos: administrador y gerencia (igual que Calidad de la atención).
--   · Cobro: los números que la persona ya ve en su bandeja de cobro (_wa_cobro_proys: su número, o todos si supervisa).
-- Cuenta mensajes del cliente (recibidos), de personas (asesor/gestor) y del bot. Las notas del sistema no cuentan.
-- Agrupa primero por hora UTC (barato) y convierte a hora de Honduras solo esas filas.

create index if not exists wa_mensajes_enviado_idx on public.wa_mensajes (enviado_en);

create or replace function public.wa_flujo(p_desde date, p_hasta date, p_canal text default null, p_proyecto text default null)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_cred boolean := coalesce((select mi_rol()) = 'admin', false)
    or exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and 'gerente' = any(coalesce(p.roles_extra, '{}')));
  v_proys text[] := array(select _wa_cobro_proys());
  v jsonb;
begin
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Revise las fechas'; end if;
  if p_hasta - p_desde > 92 then raise exception 'Elija un período de 3 meses o menos'; end if;
  if p_canal is not null and p_canal not in ('creditos', 'cobro') then raise exception 'Bandeja no válida'; end if;
  if p_canal = 'creditos' and not v_cred then raise exception 'Solo el administrador o la gerencia ven la bandeja de créditos'; end if;
  if p_canal = 'cobro' and cardinality(v_proys) = 0 then raise exception 'No tiene acceso a la bandeja de cobro'; end if;
  if p_canal is null and not v_cred and cardinality(v_proys) = 0 then raise exception 'No tiene acceso a las bandejas de WhatsApp'; end if;

  with m as materialized (
    select x.enviado_en, x.canal, x.autor, x.telefono from wa_mensajes x
     where x.enviado_en >= (p_desde::timestamp at time zone 'America/Tegucigalpa')
       and x.enviado_en < ((p_hasta + 1)::timestamp at time zone 'America/Tegucigalpa')
       and x.autor in ('cliente', 'asesor', 'bot')
       and ((x.canal = 'creditos' and v_cred and coalesce(p_canal, 'creditos') = 'creditos')
         or (x.canal = 'cobro' and coalesce(p_canal, 'cobro') = 'cobro' and x.proyecto = any(v_proys)
             and (p_proyecto is null or x.proyecto = p_proyecto)))
  ), h as (
    select date_trunc('hour', enviado_en) u, canal,
           count(*) filter (where autor = 'cliente') r, count(*) filter (where autor = 'asesor') p, count(*) filter (where autor = 'bot') b
      from m group by 1, 2
  ), d as (
    -- Honduras no cambia de horario (UTC-6 todo el año)
    select ((enviado_en - interval '6 hours') at time zone 'UTC')::date dia, count(distinct telefono) n from m where autor = 'cliente' group by 1
  )
  select jsonb_build_object(
    'h', coalesce((select jsonb_agg(jsonb_build_array(to_char(l, 'YYYY-MM-DD'), extract(hour from l)::int, canal, r, p, b) order by l)
                     from (select u at time zone 'America/Tegucigalpa' l, canal, r, p, b from h) x), '[]'::jsonb),
    'd', coalesce((select jsonb_agg(jsonb_build_array(to_char(dia, 'YYYY-MM-DD'), n) order by dia) from d), '[]'::jsonb),
    'n', (select count(distinct telefono) from m where autor = 'cliente'),
    'creditos', v_cred, 'cobro', cardinality(v_proys) > 0)
  into v;
  return v;
end $$;
revoke all on function public.wa_flujo(date, date, text, text) from public, anon;
grant execute on function public.wa_flujo(date, date, text, text) to authenticated;
