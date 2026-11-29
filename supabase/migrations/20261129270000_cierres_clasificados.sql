-- Canceladas (desistidas) que en realidad son denegadas: se reclasifican por el texto del motivo.
-- Denegadas = denegadas en análisis + rechazadas en verificación + canceladas cuyo motivo es no cumplir un requisito.
-- Un analista o administrador puede pasar un motivo de un lado a otro (tabla motivos_clase); manda sobre las palabras clave.

create or replace function norm_motivo(t text) returns text language sql immutable as $$
  select trim(regexp_replace(translate(lower(coalesce(t, '')), 'áéíóúüñ', 'aeiouun'), '\s+', ' ', 'g'))
$$;

create table if not exists motivos_clase (
  clave text primary key,
  clase text not null check (clase in ('cliente', 'denegada')),
  por uuid, en timestamptz not null default now());
alter table motivos_clase enable row level security;

create or replace function cierre_clasif(p_estado text, p_texto text, out clase text, out grupo text)
language plpgsql stable security definer set search_path = public as $$
declare t text := norm_motivo(p_texto); ov text; gden text;
begin
  if t = '' then t := 'sin motivo escrito'; end if;
  gden := case
    when t ~ 'zona|cobertura|accesible|rural|laminas|cuarteria|montan|no entran carros|fuera de (sps|la ciudad)|no se encuentra (en|dentro)|vive en el progreso' then 'Zona no accesible o fuera de cobertura'
    when t ~ 'incongru|incoheren|falsific|falsa|minti|dudos|\mraro|misterios|informal|no vive|ya no vive|por mensaje|habia dicho|vive en .* (habia dicho|dijo|por mensaje)' then 'La información no coincide, es falsa o dudosa'
    when t ~ 'ingreso|deduccion|comprobante|minimo requerido|paga ni seguridad' then 'Ingresos insuficientes o sin comprobantes'
    when t ~ 'historial|tardio|jarsoft|\myit\M|recuperacion|reestructuracion|termino mal|ultima oportunidad|problematico' then 'Mal historial de pagos o deuda anterior'
    when t ~ 'laborando|antiguedad|menor de|tiempo requerido' then 'No cumple el tiempo laborando o la edad'
    when t ~ 'policia|colaborador|comerciante|\m911\M|inventario' then 'Perfil que no se atiende'
    when t ~ 'disponible|aumento|tipo b|linea de credito|no podra optar|no aplica|no aplico|aplica solo|vuelva a intentar|refiere|presencial|desbloque' then 'No aplica por política, línea o disponible'
    when t ~ 'deneg|se rechaza|rechaz' then 'Otros motivos de denegación'
    else null end;
  if p_estado in ('denegada', 'rechazada_verificacion') then
    clase := 'denegada';
    grupo := coalesce(gden, case when p_estado = 'rechazada_verificacion' and t ~ 'no continu|cancel|no confirm|no atend|no respond|emergencia'
                                 then 'El cliente no continuó o no respondió (rechazada en verificación)'
                                 else 'Otros motivos de denegación' end);
    return;
  end if;
  select mc.clase into ov from motivos_clase mc where mc.clave = t;
  clase := coalesce(ov, case when gden is not null then 'denegada' else 'cliente' end);
  if clase = 'denegada' then grupo := coalesce(gden, 'Otros motivos de denegación'); return; end if;
  grupo := case
    when t ~ 'visita|acceso para' then 'No aceptó la visita de verificación'
    when t ~ 'no continu|no contonu|no sigu|continuo' then 'No continuó el proceso'
    when t ~ 'respond|respuesta|no confirm|no atend|no contest' then 'No respondió'
    when t ~ 'no acept|alto el interes|necesitaba mas|queria|nuevo limite' then 'No aceptó el monto, la cuota o la tasa'
    when t ~ 'cancel|desisti|pensara' then 'Canceló o lo va a pensar'
    when t ~ 'otra solicitud|otra con id|se creo otra|se hizo otra|se hara otra' then 'Se creó otra solicitud'
    when t ~ 'viaje|emergencia|ya no estoy|sabado|se hara el tramite|encontrara' then 'De viaje o no disponible por ahora'
    when t ~ 'prueba|xxxx|se corregira' then 'Pruebas o correcciones internas'
    else 'Otros motivos del cliente' end;
end $$;
revoke execute on function cierre_clasif(text, text) from public, anon, authenticated;

create or replace function cierres_json(p_ids bigint[]) returns jsonb
language sql stable security definer set search_path = public as $$
  with c as (
    select s.id, s.estado, s.dictamen_en,
      case s.estado when 'desistida' then nullif(trim(s.motivo_cierre), '')
                    when 'denegada' then coalesce(nullif(trim(s.dictamen_nota), ''), nullif(trim(s.motivo_cierre), ''))
                    else coalesce(nullif(trim(s.verificacion_nota), ''), nullif(trim(s.motivo_cierre), '')) end txt
      from solicitudes s where s.id = any(p_ids) and s.estado in ('desistida', 'denegada', 'rechazada_verificacion')),
  k as (select c.id, c.estado, c.dictamen_en, coalesce(c.txt, 'Sin motivo escrito') t, cl.clase, cl.grupo
          from c cross join lateral cierre_clasif(c.estado, c.txt) cl),
  g as (select clase, grupo, count(*) n from k group by 1, 2),
  d as (select clase, grupo, t, estado, count(*) n from k group by 1, 2, 3, 4)
  select jsonb_build_object(
    'canceladas', (select count(*) from k where clase = 'cliente'),
    'canceladas_tras_aprobar', (select count(*) from k where clase = 'cliente' and dictamen_en is not null),
    'den_analisis', (select count(*) from k where estado = 'denegada'),
    'den_verificacion', (select count(*) from k where estado = 'rechazada_verificacion'),
    'den_reclasificadas', (select count(*) from k where estado = 'desistida' and clase = 'denegada'),
    'motivos_canceladas', (select coalesce(jsonb_agg(jsonb_build_object('g', g.grupo, 'n', g.n, 'det', (
          select jsonb_agg(jsonb_build_object('t', z.t, 'n', z.dn, 'e', z.estado) order by z.dn desc, z.t)
            from (select t, estado, sum(n) dn from d where d.clase = g.clase and d.grupo = g.grupo group by 1, 2) z)) order by g.n desc), '[]'::jsonb)
        from g where g.clase = 'cliente'),
    'motivos_denegadas', (select coalesce(jsonb_agg(jsonb_build_object('g', g.grupo, 'n', g.n, 'det', (
          select jsonb_agg(jsonb_build_object('t', z.t, 'n', z.dn, 'e', z.estado) order by z.dn desc, z.t)
            from (select t, estado, sum(n) dn from d where d.clase = g.clase and d.grupo = g.grupo group by 1, 2) z)) order by g.n desc), '[]'::jsonb)
        from g where g.clase = 'denegada'));
$$;
revoke execute on function cierres_json(bigint[]) from public, anon, authenticated;

do $$
declare d text;
begin
  d := pg_get_functiondef('estadisticas(date,date)'::regprocedure);
  d := replace(d, '''rechazadas_verif'', (select count(*) from base where estado = ''rechazada_verificacion''),',
    '''rechazadas_verif'', (select count(*) from base where estado = ''rechazada_verificacion''),
    ''cierres'', cierres_json(array(select id from base)),');
  if position('cierres_json' in d) = 0 then raise exception 'No se encontró rechazadas_verif'; end if;
  execute d;
end $$;

-- Pasar un motivo de canceladas a denegadas (o volver); p_clase null = automático por palabras clave
create or replace function motivo_clasificar(p_texto text, p_clase text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := norm_motivo(p_texto);
begin
  if not tiene_rol('analista') then raise exception 'Sin permiso'; end if;
  if t = '' or t = 'sin motivo escrito' then raise exception 'Ese motivo no tiene texto'; end if;
  if p_clase is null then delete from motivos_clase where clave = t;
  elsif p_clase in ('cliente', 'denegada') then
    insert into motivos_clase (clave, clase, por) values (t, p_clase, auth.uid())
    on conflict (clave) do update set clase = excluded.clase, por = excluded.por, en = now();
  else raise exception 'Clase no válida'; end if;
end $$;
grant execute on function motivo_clasificar(text, text) to authenticated;
