-- Estadísticas · Rendimiento por persona (top por función) y ritmo de cada persona.
-- Solo cuenta trabajo de crédito (sol_credito: sin cambio de modalidad ni reestructuración) + gestiones de cobro de la campaña.
create or replace function rendimiento_personas(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare tz text := 'America/Tegucigalpa'; d0 timestamptz; d1 timestamptz; r jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  d0 := (p_desde::timestamp) at time zone tz;
  d1 := ((p_hasta + 1)::timestamp) at time zone tz;
  with
  ev as (
    select e.usuario_id u, e.de_estado de, e.a_estado a, e.accion, e.creado_en en, e.duracion_habil_seg::numeric seg, s.id sid, s.asesor_id
    from eventos e join sol_credito() s on s.id = e.solicitud_id
    where e.creado_en >= d0 and e.creado_en < d1 and e.usuario_id is not null and not coalesce(s.importado, false)
      and e.a_estado is not null and e.de_estado is distinct from e.a_estado),
  vis as (
    select v.verificador_id u, v.creado_en en, v.resultado from visitas v join sol_credito() s on s.id = v.solicitud_id
    where v.creado_en >= d0 and v.creado_en < d1 and v.verificador_id is not null),
  gest as (select g.autor_id u, g.creado_en en, g.resultado from niv_gestiones g where g.creado_en >= d0 and g.creado_en < d1 and g.autor_id is not null),
  cap as (
    select s.asesor_id u, count(*) n, sum(capital_colocado(s)) c from sol_credito() s
    where s.estado = 'desembolsada' and dia_colocacion(s) between p_desde and p_hasta and s.asesor_id is not null group by 1),
  apr as (
    select asesor_id u, count(*) filter (where a = 'aprobada') ap, count(*) filter (where a = 'denegada') den
    from ev where de = 'en_analisis' and a in ('aprobada','denegada') and asesor_id is not null group by 1),
  captura as (
    select u, count(*) filter (where de is null and a = 'borrador') creadas,
      count(*) filter (where de = 'borrador' and a = 'en_analisis') enviadas,
      percentile_cont(.5) within group (order by seg) filter (where de = 'borrador' and a = 'en_analisis') med
    from ev group by u),
  ana as (
    select u, count(*) filter (where a in ('aprobada','denegada')) dict, count(*) filter (where a = 'aprobada') ap,
      count(*) filter (where a = 'denegada') den, count(*) filter (where a = 'borrador') dev,
      percentile_cont(.5) within group (order by seg) filter (where a in ('aprobada','denegada')) med
    from ev where de = 'en_analisis' group by u),
  ver as (
    select u, count(*) ver, count(*) filter (where a = 'rechazada_verificacion') rech, percentile_cont(.5) within group (order by seg) med
    from ev where de = 'por_verificar' and a in ('desembolso_pendiente','desembolsada','rechazada_verificacion') group by u),
  visn as (select u, count(*) n, count(*) filter (where resultado = 'rechazada') rech from vis group by u),
  des as (select u, count(*) n, percentile_cont(.5) within group (order by seg) med from ev where de = 'desembolso_pendiente' and a = 'desembolsada' group by u),
  cob as (
    select u, count(*) gest, count(*) filter (where resultado in ('acepta','no_interesa','lo_pensara','volver_llamar','solicitud')) contact,
      count(*) filter (where resultado in ('acepta','solicitud')) acep, count(*) filter (where resultado = 'solicitud') sols
    from gest group by u),
  acts as (select u, en from ev union all select u, en from vis union all select u, en from gest),
  dia as (
    select u, (en at time zone tz)::date d, count(*) n,
      min((en at time zone tz)::time) ini, max((en at time zone tz)::time) fin
    from acts group by u, (en at time zone tz)::date),
  hora as (select u, extract(hour from en at time zone tz)::int h, count(*) n from acts group by 1, 2),
  gente as (select distinct u from (select u from acts union select u from cap) x)
  select jsonb_build_object(
    'personas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'rol', p.rol) order by p.nombre), '[]')
                 from perfiles p where p.id in (select u from gente)),
    'captura', (select coalesce(jsonb_agg(jsonb_build_object('id', z.u, 'creadas', coalesce(c.creadas,0), 'enviadas', coalesce(c.enviadas,0),
                  'desembolsadas', coalesce(x.n,0), 'capital', coalesce(x.c,0), 'aprobadas', coalesce(a.ap,0), 'denegadas', coalesce(a.den,0), 'med', round(c.med))), '[]')
                from (select u from captura where creadas + enviadas > 0 union select u from cap) z
                left join captura c on c.u = z.u left join cap x on x.u = z.u left join apr a on a.u = z.u),
    'analisis', (select coalesce(jsonb_agg(jsonb_build_object('id', u, 'dictamenes', dict, 'aprobadas', ap, 'denegadas', den, 'devueltas', dev, 'med', round(med))), '[]')
                 from ana where dict + dev > 0),
    'verificacion', (select coalesce(jsonb_agg(jsonb_build_object('id', z.u, 'verificaciones', coalesce(v.ver,0), 'rechazadas', coalesce(v.rech,0),
                       'visitas', coalesce(n.n,0), 'visitas_rech', coalesce(n.rech,0), 'med', round(v.med))), '[]')
                     from (select u from ver union select u from visn) z left join ver v on v.u = z.u left join visn n on n.u = z.u),
    'desembolso', (select coalesce(jsonb_agg(jsonb_build_object('id', u, 'desembolsos', n, 'med', round(med))), '[]') from des),
    'cobro', (select coalesce(jsonb_agg(jsonb_build_object('id', u, 'gestiones', gest, 'contactados', contact, 'aceptaron', acep, 'solicitudes', sols)), '[]') from cob),
    'dias', (select coalesce(jsonb_agg(jsonb_build_object('id', u, 'dia', d, 'n', n, 'ini', to_char(ini, 'HH24:MI'), 'fin', to_char(fin, 'HH24:MI')) order by d), '[]') from dia),
    'horas', (select coalesce(jsonb_agg(jsonb_build_object('id', u, 'h', h, 'n', n)), '[]') from hora)
  ) into r;
  return r;
end $$;
revoke all on function rendimiento_personas(date, date) from public, anon;
grant execute on function rendimiento_personas(date, date) to authenticated, service_role;
