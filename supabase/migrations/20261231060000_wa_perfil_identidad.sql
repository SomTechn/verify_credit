-- Datos del documento a la par de la foto (31-dic-2026, pedido de Somar): el perfil del chat guarda también
--   cliente_nombre (nombre completo como sale en la identidad, hasta 120 letras) y dni (13 dígitos),
-- y en cada pago de ingresos el archivo de donde salió (d = id del mensaje). Solo cambia la limpieza del perfil.
create or replace function public.wa_ing_limpio(v jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(v) is distinct from 'object' then null else
    jsonb_strip_nulls(jsonb_build_object(
      'tp', case when v->>'tp' in ('Semanal','Quincenal','Mensual') then v->>'tp' end,
      'p', coalesce((
        select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('f', x->>'f', 'm', round((x->>'m')::numeric, 2),
                 'd', case when (x->>'d') ~ '^\d{1,18}$' then (x->>'d')::bigint end)) order by x->>'f')
        from (
          select x from jsonb_array_elements(case when jsonb_typeof(v->'p') = 'array' then v->'p' else '[]'::jsonb end) as e(x)
          where jsonb_typeof(x) = 'object'
            and (x->>'f') ~ '^\d{4}-\d{2}-\d{2}$'
            and (x->>'m') ~ '^\d{1,7}(\.\d{1,2})?$'
            and (x->>'m')::numeric between 1 and 1000000
          limit 12
        ) s), '[]'::jsonb)
    )) end
$$;

create or replace function public.wa_perfil_limpio(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, case when k = 'docs' then public.wa_docs_limpio(v)
                                           when k = 'ing' then public.wa_ing_limpio(v)
                                           when k = 'cliente_nombre' then to_jsonb(left(regexp_replace(trim(v #>> '{}'), '\s+', ' ', 'g'), 120))
                                           when k = 'dni' then to_jsonb(regexp_replace(v #>> '{}', '\D', '', 'g'))
                                           else v end), '{}'::jsonb)
  from jsonb_each(coalesce(p, '{}'::jsonb)) as e(k, v)
  where k in ('empresa','puesto','antiguedad','ciudad','sector','colonia','nota','docs','ing','cliente_nombre','dni')
    and v is not null and v <> 'null'::jsonb and v <> '""'::jsonb
    and (k <> 'dni' or length(regexp_replace(v #>> '{}', '\D', '', 'g')) = 13)
    and (k <> 'cliente_nombre' or length(trim(v #>> '{}')) >= 3)
$$;
