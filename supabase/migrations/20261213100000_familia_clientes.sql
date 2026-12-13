-- Familia y referencias entre clientes (13-dic-2026, pedido de Somar)
-- Lazos confirmados entre clientes (o con personas que no son clientes), sugerencias que salen de los datos
-- y contactos a familiares desde Cobro para localizar al cliente atrasado.
-- Reglas de contacto (Normas de transparencia CNBS 2022, art. 8 num. 23): mensaje neutro sin mencionar deuda ni montos,
-- una vez por semana por persona, lunes a sábado de 8 a 20 y domingo de 9 a 13, y quien pida no ser contactado no se vuelve a contactar.

-- ---------- tablas
create table if not exists public.clientes_vinculos (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  pariente_id bigint references public.clientes(id) on delete cascade,
  nombre text,
  telefono text,
  parentesco text,               -- el pariente es [parentesco] del cliente
  es_aval boolean not null default false,  -- el pariente firmó como aval del cliente
  origen text not null default 'manual' check (origen in ('manual', 'referencia', 'hoja', 'referido', 'referente', 'apellidos', 'cobro')),
  estado text not null default 'confirmado' check (estado in ('confirmado', 'descartado')),
  nota text,
  creado_por uuid default auth.uid(),
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  check (pariente_id is not null or nullif(trim(nombre), '') is not null),
  check (pariente_id is distinct from cliente_id),
  check (estado = 'descartado' or parentesco is not null)
);
create unique index if not exists clientes_vinculos_par on public.clientes_vinculos (least(cliente_id, pariente_id), greatest(cliente_id, pariente_id)) where pariente_id is not null;
create index if not exists clientes_vinculos_cli on public.clientes_vinculos (cliente_id);
create index if not exists clientes_vinculos_par_id on public.clientes_vinculos (pariente_id);
alter table public.clientes_vinculos enable row level security;

create table if not exists public.cobro_familia_contactos (
  id bigserial primary key,
  cliente_id bigint references public.clientes(id) on delete set null,
  clave text not null,
  vinculo_id bigint references public.clientes_vinculos(id) on delete set null,
  ref_id bigint,
  persona_nombre text not null,
  persona_tel text,              -- 8 dígitos
  parentesco text,
  tipo text not null default 'familia' check (tipo in ('familia', 'aval')),
  canal text not null check (canal in ('whatsapp', 'llamada')),
  resultado text not null check (resultado in ('enviado', 'avisara', 'otro_numero', 'otra_direccion', 'no_sabe', 'no_contactar', 'sin_respuesta')),
  dato text,                     -- otro número u otra dirección que dio
  comentario text,
  gestion_id bigint,
  autor_id uuid default auth.uid(),
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz
);
create index if not exists cobro_familia_contactos_tel on public.cobro_familia_contactos (persona_tel, creado_en desc);
create index if not exists cobro_familia_contactos_clave on public.cobro_familia_contactos (clave, creado_en desc);
alter table public.cobro_familia_contactos enable row level security;

-- para pasar de la clave de Cobro al cliente
create index if not exists clientes_clave_cobro on public.clientes ((coalesce(nullif(trim(cod_yit), ''), public._rf_key(nombre))));

-- ---------- ayudantes
create or replace function public._fam_pars() returns text[] language sql immutable as $$
  select array['madre','padre','padre_madre','hijo','hija','hijo_a','hermano','hermana','hermano_a','esposo','esposa','esposo_a',
               'abuelo','abuela','abuelo_a','nieto','nieta','nieto_a','tio','tia','tio_a','sobrino','sobrina','sobrino_a',
               'primo','prima','primo_a','suegro','suegra','suegro_a','yerno','nuera','yerno_nuera','cunado','cunada','cunado_a',
               'otro_familiar','amigo','vecino','companero']
$$;

-- Si el pariente es P del cliente, el cliente es _fam_inv(P, sexo del cliente) del pariente
create or replace function public._fam_inv(p text, sx text) returns text language sql immutable as $$
  select case
    when p in ('madre','padre','padre_madre') then case sx when 'M' then 'hijo' when 'F' then 'hija' else 'hijo_a' end
    when p in ('hijo','hija','hijo_a') then case sx when 'M' then 'padre' when 'F' then 'madre' else 'padre_madre' end
    when p in ('hermano','hermana','hermano_a') then case sx when 'M' then 'hermano' when 'F' then 'hermana' else 'hermano_a' end
    when p in ('esposo','esposa','esposo_a') then case sx when 'M' then 'esposo' when 'F' then 'esposa' else 'esposo_a' end
    when p in ('abuelo','abuela','abuelo_a') then case sx when 'M' then 'nieto' when 'F' then 'nieta' else 'nieto_a' end
    when p in ('nieto','nieta','nieto_a') then case sx when 'M' then 'abuelo' when 'F' then 'abuela' else 'abuelo_a' end
    when p in ('tio','tia','tio_a') then case sx when 'M' then 'sobrino' when 'F' then 'sobrina' else 'sobrino_a' end
    when p in ('sobrino','sobrina','sobrino_a') then case sx when 'M' then 'tio' when 'F' then 'tia' else 'tio_a' end
    when p in ('primo','prima','primo_a') then case sx when 'M' then 'primo' when 'F' then 'prima' else 'primo_a' end
    when p in ('suegro','suegra','suegro_a') then case sx when 'M' then 'yerno' when 'F' then 'nuera' else 'yerno_nuera' end
    when p in ('yerno','nuera','yerno_nuera') then case sx when 'M' then 'suegro' when 'F' then 'suegra' else 'suegro_a' end
    when p in ('cunado','cunada','cunado_a') then case sx when 'M' then 'cunado' when 'F' then 'cunada' else 'cunado_a' end
    else p end
$$;

-- Nombre del parentesco para el historial
create or replace function public._fam_label(p text) returns text language sql immutable as $$
  select case p when 'padre_madre' then 'padre o madre' when 'hijo_a' then 'hijo(a)' when 'hermano_a' then 'hermano(a)' when 'esposo_a' then 'pareja'
    when 'abuelo_a' then 'abuelo(a)' when 'nieto_a' then 'nieto(a)' when 'tio' then 'tío' when 'tia' then 'tía' when 'tio_a' then 'tío(a)'
    when 'sobrino_a' then 'sobrino(a)' when 'primo_a' then 'primo(a)' when 'suegro_a' then 'suegro(a)' when 'yerno_nuera' then 'yerno o nuera'
    when 'cunado' then 'cuñado' when 'cunada' then 'cuñada' when 'cunado_a' then 'cuñado(a)' when 'otro_familiar' then 'familiar'
    when 'companero' then 'compañero de trabajo' else p end
$$;

-- Parentesco escrito a mano en una referencia → código
create or replace function public._fam_par_txt(t text) returns text language sql immutable as $$
  select case
    when x ~ '^(mama|madre)' then 'madre' when x ~ '^(papa|padre)' then 'padre'
    when x ~ '^hermana' then 'hermana' when x ~ '^hermano' then 'hermano'
    when x ~ '^hija' then 'hija' when x ~ '^hijo' then 'hijo'
    when x ~ '^(esposa|mujer)' then 'esposa' when x ~ '^(esposo|marido)' then 'esposo' when x ~ '^(conyuge|pareja|companer[oa] de hogar|companer[oa] de vida|novi[oa])' then 'esposo_a'
    when x ~ '^abuela' then 'abuela' when x ~ '^abuelo' then 'abuelo' when x ~ '^nieta' then 'nieta' when x ~ '^nieto' then 'nieto'
    when x ~ '^tia' then 'tia' when x ~ '^tio' then 'tio' when x ~ '^sobrina' then 'sobrina' when x ~ '^sobrino' then 'sobrino'
    when x ~ '^prima' then 'prima' when x ~ '^primo' then 'primo' when x ~ '^suegra' then 'suegra' when x ~ '^suegro' then 'suegro'
    when x ~ '^yerno' then 'yerno' when x ~ '^nuera' then 'nuera' when x ~ '^cunada' then 'cunada' when x ~ '^cunado' then 'cunado'
    when x ~ '^(amig)' then 'amigo' when x ~ '^(vecin)' then 'vecino' when x ~ '^(companer|compa)' then 'companero'
    when x ~ '(familiar|pariente)' then 'otro_familiar'
    else null end
  from (select lower(translate(trim(coalesce(t, '')), 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun')) x) s
$$;

create or replace function public._fam_cli_de_clave(p_clave text) returns bigint language sql stable security definer set search_path to 'public' as $$
  select coalesce(
    (select cliente_id from cobro_p_actual where clave = p_clave and cliente_id is not null limit 1),
    (select id from clientes where coalesce(nullif(trim(cod_yit), ''), _rf_key(nombre)) = p_clave and not coalesce(es_prueba, false) order by id limit 1))
$$;

-- Cómo va el cliente en Cobro: días de atraso (cuota que cuenta más vieja) y si tiene préstamo con saldo
create or replace function public._fam_estado(p_clave text) returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
    'dias', (select _cobro_hoy() - min(fecha_cuota) from cobro_q_actual where clave = p_clave and cuenta and fecha_cuota < _cobro_hoy()),
    'prest', exists (select 1 from cobro_p_actual where clave = p_clave and coalesce(balance_total, 0) > 0.5))
$$;

-- Horario permitido para contactar a un tercero (hora de Honduras)
create or replace function public._fam_horario() returns jsonb language sql stable as $$
  select jsonb_build_object('ok', case when d = 0 then h >= 9 and h < 13 else h >= 8 and h < 20 end,
                            'txt', case when d = 0 then 'Los domingos solo de 9 a 1' else 'De lunes a sábado de 8 a 8' end)
  from (select extract(dow from now() at time zone 'America/Tegucigalpa')::int d, extract(hour from now() at time zone 'America/Tegucigalpa')::int h) t
$$;

create or replace function public._fam_puede_cli(p_cliente bigint) returns boolean language sql stable security definer set search_path to 'public' as $$
  select _nuc_puede_editar() or coalesce(_cobro_puede_cliente(_cobro_clave_cli(p_cliente)), false)
$$;

-- Sugerencias de familiares que salen de los datos (sin los pares ya confirmados o descartados)
create or replace function public._fam_sugerencias(p_id bigint) returns jsonb language sql stable security definer set search_path to 'public' as $$
  with c as (select id, nombre, _cl_tel(telefono) tel, _cl_tel(referente_telefono) rtel, dni from clientes where id = p_id),
  cli as (select id, nombre, _cl_tel(telefono) tel from clientes where not coalesce(es_prueba, false) and coalesce(activo, true) and length(_cl_tel(telefono)) = 8),
  hoja as (select (r->>'nombre') nombre, (r->>'par') par, _cl_tel(r->>'tel') tel
             from c join solicitudes s on (length(c.tel) = 8 and _cl_tel(s.telefono) = c.tel) or (nullif(trim(c.dni), '') is not null and s.dni = c.dni)
             cross join lateral jsonb_array_elements(case when jsonb_typeof(s.datos_cliente->'hoja'->'refs') = 'array' then s.datos_cliente->'hoja'->'refs' else '[]'::jsonb end) r),
  cand as (
    select cli.id, 'referencia' origen, _fam_par_txt(r.parentesco) par, 'Está en sus referencias' || coalesce(' como ' || lower(nullif(trim(r.parentesco), '')), '') razon, 1 peso
      from clientes_referencias r join cli on cli.tel = _cl_tel(r.celular) where r.cliente_id = p_id
    union all
    select cli.id, 'hoja', _fam_par_txt(h.par), 'Está en las referencias de su solicitud' || coalesce(' como ' || lower(nullif(trim(h.par), '')), ''), 1
      from hoja h join cli on cli.tel = h.tel where length(h.tel) = 8
    union all  -- este cliente aparece en las referencias del otro
    select r.cliente_id, 'referencia', _fam_inv(_fam_par_txt(r.parentesco), (select sexo from clientes where id = p_id)),
           'Tiene a este cliente en sus referencias' || coalesce(' como ' || lower(nullif(trim(r.parentesco), '')), ''), 1
      from clientes_referencias r, c where length(c.tel) = 8 and _cl_tel(r.celular) = c.tel and r.cliente_id <> p_id
    union all
    select cli.id, 'referente', null, 'Recomendó a este cliente', 2 from c join cli on cli.tel = c.rtel where length(c.rtel) = 8
    union all  -- clientes que este cliente refirió
    select x.id, 'referente', null, 'Llegó por recomendación de este cliente', 2
      from c join clientes x on length(c.tel) = 8 and _cl_tel(x.referente_telefono) = c.tel and not coalesce(x.es_prueba, false)
    union all
    select cli.id, 'referido', null, 'Recomendó a este cliente (en la solicitud)', 2
      from c join solicitudes s on length(c.tel) = 8 and _cl_tel(s.telefono) = c.tel join cli on cli.tel = _cl_tel(s.referido_telefono)
    union all
    select cli.id, 'referido', null, 'Llegó por recomendación de este cliente (en la solicitud)', 2
      from c join solicitudes s on length(c.tel) = 8 and _cl_tel(s.referido_telefono) = c.tel join cli on cli.tel = _cl_tel(s.telefono)
    union all  -- mismos dos apellidos (solo si el grupo es pequeño, para no sugerir de más)
    select x.id, 'apellidos', null, 'Tiene los mismos dos apellidos', 3
      from c, lateral (select regexp_split_to_array(_rf_key(c.nombre), '-') p) a
      join lateral (select id, nombre from clientes x where x.id <> p_id and not coalesce(x.es_prueba, false)
                      and array_length(a.p, 1) >= 3
                      and _rf_key(x.nombre) like '%-' || a.p[array_length(a.p, 1) - 1] || '-' || a.p[array_length(a.p, 1)]) x on true
      where (select count(*) from clientes y where not coalesce(y.es_prueba, false) and array_length(a.p, 1) >= 3
               and _rf_key(y.nombre) like '%-' || a.p[array_length(a.p, 1) - 1] || '-' || a.p[array_length(a.p, 1)]) <= 6
  ),
  g as (select id, min(peso) peso, (array_agg(origen order by peso))[1] origen, (array_agg(par order by par is null, peso))[1] par,
               array_agg(distinct razon) razones
          from cand where id is not null and id <> p_id
           and not exists (select 1 from clientes_vinculos v where v.pariente_id is not null
                             and least(v.cliente_id, v.pariente_id) = least(p_id, cand.id) and greatest(v.cliente_id, v.pariente_id) = greatest(p_id, cand.id))
          group by id order by min(peso), id limit 8)
  select coalesce(jsonb_agg(jsonb_build_object('cliente_id', g.id, 'nombre', x.nombre, 'telefono', x.telefono, 'origen', g.origen, 'parentesco', g.par,
           'razones', to_jsonb(g.razones), 'fuerte', g.peso < 3, 'estado', _fam_estado(_cobro_clave_cli(g.id))) order by g.peso, x.nombre), '[]'::jsonb)
  from g join clientes x on x.id = g.id
$$;

-- Lazos confirmados de un cliente, vistos desde él (los dos sentidos)
create or replace function public._fam_lazos(p_id bigint) returns jsonb language sql stable security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(l order by l->>'orden', l->>'nombre'), '[]'::jsonb) from (
    select jsonb_build_object('id', v.id, 'cliente_id', v.pariente_id, 'nombre', coalesce(p.nombre, v.nombre), 'telefono', coalesce(p.telefono, v.telefono),
             'parentesco', v.parentesco, 'es_aval', v.es_aval, 'aval_de', false, 'origen', v.origen, 'nota', v.nota, 'propio', true,
             'estado', case when v.pariente_id is not null then _fam_estado(_cobro_clave_cli(v.pariente_id)) end, 'orden', '1') l
      from clientes_vinculos v left join clientes p on p.id = v.pariente_id
     where v.cliente_id = p_id and v.estado = 'confirmado'
    union all
    select jsonb_build_object('id', v.id, 'cliente_id', v.cliente_id, 'nombre', p.nombre, 'telefono', p.telefono,
             'parentesco', _fam_inv(v.parentesco, p.sexo), 'es_aval', false, 'aval_de', v.es_aval, 'origen', v.origen, 'nota', v.nota, 'propio', false,
             'estado', _fam_estado(_cobro_clave_cli(v.cliente_id)), 'orden', '1')
      from clientes_vinculos v join clientes p on p.id = v.cliente_id
     where v.pariente_id = p_id and v.estado = 'confirmado'
  ) t
$$;

-- Referencias de la hoja de la solicitud que no están ya en las referencias del cliente
create or replace function public._fam_hoja(p_id bigint) returns jsonb language sql stable security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(distinct jsonb_build_object('nombre', trim(r->>'nombre'), 'parentesco', r->>'par', 'telefono', r->>'tel')), '[]'::jsonb)
    from clientes c join solicitudes s on (length(_cl_tel(c.telefono)) = 8 and _cl_tel(s.telefono) = _cl_tel(c.telefono)) or (nullif(trim(c.dni), '') is not null and s.dni = c.dni)
    cross join lateral jsonb_array_elements(case when jsonb_typeof(s.datos_cliente->'hoja'->'refs') = 'array' then s.datos_cliente->'hoja'->'refs' else '[]'::jsonb end) r
   where c.id = p_id and nullif(trim(r->>'nombre'), '') is not null
     and not exists (select 1 from clientes_referencias x where x.cliente_id = p_id and length(_cl_tel(x.celular)) = 8 and _cl_tel(x.celular) = _cl_tel(r->>'tel'))
$$;

-- ---------- ficha del cliente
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
                      where r.cliente_id = p_id));
end $$;

create or replace function public.cliente_vinculo_guardar(p_cliente_id bigint, p_id bigint, p_pariente_id bigint, p_nombre text, p_telefono text,
  p_parentesco text, p_es_aval boolean default false, p_origen text default 'manual', p_nota text default null) returns bigint
language plpgsql security definer set search_path to 'public' as $$
declare v_id bigint;
begin
  if not _fam_puede_cli(p_cliente_id) then raise exception 'Sin permiso'; end if;
  if p_parentesco is null or not (p_parentesco = any(_fam_pars())) then raise exception 'Elija el parentesco'; end if;
  if p_origen is null or p_origen not in ('manual', 'referencia', 'hoja', 'referido', 'referente', 'apellidos', 'cobro') then p_origen := 'manual'; end if;
  if p_pariente_id is not null then
    if p_pariente_id = p_cliente_id then raise exception 'No puede ser familiar de sí mismo'; end if;
    if not exists (select 1 from clientes where id = p_pariente_id) then raise exception 'Cliente no encontrado'; end if;
    -- un solo lazo por par: el nuevo reemplaza al anterior (en cualquier sentido)
    delete from clientes_vinculos where pariente_id is not null and least(cliente_id, pariente_id) = least(p_cliente_id, p_pariente_id)
      and greatest(cliente_id, pariente_id) = greatest(p_cliente_id, p_pariente_id) and id is distinct from p_id;
  elsif nullif(trim(p_nombre), '') is null then raise exception 'Escriba el nombre';
  end if;
  if p_id is null then
    insert into clientes_vinculos (cliente_id, pariente_id, nombre, telefono, parentesco, es_aval, origen, nota)
    values (p_cliente_id, p_pariente_id, case when p_pariente_id is null then trim(p_nombre) end, case when p_pariente_id is null then nullif(trim(p_telefono), '') end,
            p_parentesco, coalesce(p_es_aval, false), p_origen, nullif(trim(p_nota), '')) returning id into v_id;
  else
    update clientes_vinculos set pariente_id = p_pariente_id, nombre = case when p_pariente_id is null then trim(p_nombre) end,
      telefono = case when p_pariente_id is null then nullif(trim(p_telefono), '') end, parentesco = p_parentesco, es_aval = coalesce(p_es_aval, false),
      nota = nullif(trim(p_nota), ''), estado = 'confirmado', actualizado_en = now()
     where id = p_id and cliente_id = p_cliente_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró el familiar'; end if;
  end if;
  return v_id;
end $$;

-- "No es familia" / "Solo la refirió": la sugerencia no vuelve a salir
create or replace function public.cliente_vinculo_descartar(p_cliente_id bigint, p_pariente_id bigint, p_motivo text default 'no_familia') returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not _fam_puede_cli(p_cliente_id) then raise exception 'Sin permiso'; end if;
  if p_pariente_id is null or p_pariente_id = p_cliente_id then raise exception 'Cliente no válido'; end if;
  if exists (select 1 from clientes_vinculos where pariente_id is not null and least(cliente_id, pariente_id) = least(p_cliente_id, p_pariente_id)
               and greatest(cliente_id, pariente_id) = greatest(p_cliente_id, p_pariente_id)) then return; end if;
  insert into clientes_vinculos (cliente_id, pariente_id, estado, origen, nota)
  values (p_cliente_id, p_pariente_id, 'descartado', 'manual', case p_motivo when 'solo_refirio' then 'Solo lo recomendó' else 'No es familia' end);
end $$;

create or replace function public.cliente_vinculo_borrar(p_id bigint) returns void language plpgsql security definer set search_path to 'public' as $$
declare v clientes_vinculos;
begin
  select * into v from clientes_vinculos where id = p_id; if v.id is null then return; end if;
  if not (_fam_puede_cli(v.cliente_id) or (v.pariente_id is not null and _fam_puede_cli(v.pariente_id))) then raise exception 'Sin permiso'; end if;
  delete from clientes_vinculos where id = p_id;
end $$;

-- ---------- Cobro: familiares y referencias que ayudan a localizar al cliente
create or replace function public._fam_personas(p_cid bigint) returns table (tipo text, vinculo_id bigint, ref_id bigint, cliente_id bigint, nombre text, tel text,
  parentesco text, es_aval boolean, estado jsonb, origen text) language sql stable security definer set search_path to 'public' as $$
  with l as (select x from jsonb_array_elements(_fam_lazos(p_cid)) x),
  a as (
    select case when (x->>'es_aval')::boolean then 'aval' else 'familia' end tipo, (x->>'id')::bigint vinculo_id, null::bigint ref_id, (x->>'cliente_id')::bigint cliente_id,
           x->>'nombre' nombre, _cl_tel(x->>'telefono') tel, x->>'parentesco' parentesco, (x->>'es_aval')::boolean es_aval, x->'estado' estado, 'lazo' origen, 1 ord
      from l
    union all
    select 'referencia', null, r.id, null, r.nombre, _cl_tel(r.celular), coalesce(_fam_par_txt(r.parentesco), nullif(trim(r.parentesco), '')), false, null, 'referencia', 2
      from clientes_referencias r where r.cliente_id = p_cid
    union all
    select 'referencia', null, null, null, h->>'nombre', _cl_tel(h->>'telefono'), coalesce(_fam_par_txt(h->>'parentesco'), nullif(trim(h->>'parentesco'), '')), false, null, 'hoja', 3
      from jsonb_array_elements(_fam_hoja(p_cid)) h
  )
  select distinct on (coalesce(nullif(tel, ''), 'x' || ord || coalesce(vinculo_id, ref_id, 0) || nombre)) tipo, vinculo_id, ref_id, cliente_id, nombre, nullif(tel, ''), parentesco, es_aval, estado, origen
    from a where nullif(trim(nombre), '') is not null
   order by coalesce(nullif(tel, ''), 'x' || ord || coalesce(vinculo_id, ref_id, 0) || nombre), ord
$$;

-- Último contacto con un número (de cualquier cliente) y si ya se puede volver a contactar
create or replace function public._fam_ultimo(p_tel text) returns jsonb language sql stable security definer set search_path to 'public' as $$
  select case when p_tel is null or length(p_tel) <> 8 then null else (
    select jsonb_build_object('id', k.id, 'en', k.creado_en, 'resultado', k.resultado, 'canal', k.canal, 'clave', k.clave, 'autor', split_part(coalesce(u.nombre, ''), ' ', 1),
             'otra_vez', ((k.creado_en at time zone 'America/Tegucigalpa')::date + 7),
             'no_contactar', exists (select 1 from cobro_familia_contactos z where z.persona_tel = p_tel and z.resultado = 'no_contactar'))
      from cobro_familia_contactos k left join perfiles u on u.id = k.autor_id
     where k.persona_tel = p_tel order by (k.resultado = 'no_contactar') desc, k.creado_en desc limit 1) end
$$;

create or replace function public.cobro_familia(p_clave text) returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_cid bigint; v_hor jsonb := _fam_horario(); hoy date := _cobro_hoy(); v_gest boolean; v_dias int;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  v_cid := _fam_cli_de_clave(p_clave);
  if v_cid is null then return jsonb_build_object('cliente_id', null, 'personas', '[]'::jsonb, 'sugerencias', 0, 'horario', v_hor); end if;
  v_dias := (_fam_estado(p_clave)->>'dias')::int;
  -- al aval solo se le gestiona después de gestionar al cliente (al menos una gestión en los últimos 30 días)
  v_gest := exists (select 1 from cobro_gestiones where clave = p_clave and resultado <> 'tercero' and creado_en > now() - interval '30 days');
  return jsonb_build_object('cliente_id', v_cid, 'horario', v_hor, 'dias', v_dias, 'gestionado', v_gest,
    'sugerencias', jsonb_array_length(_fam_sugerencias(v_cid)),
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
end $$;

-- Registra el contacto con el familiar o la referencia y deja la gestión "Tercero recibió mensaje" en el historial del cliente
create or replace function public.cobro_familia_registrar(p_clave text, p_persona jsonb, p_canal text, p_resultado text, p_dato text default null, p_comentario text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_cid bigint; v_tel text; v_nom text; v_par text; v_tipo text; v_u jsonb; v_hor jsonb := _fam_horario(); v_id bigint; g jsonb; v_txt text;
  v_vid bigint := nullif(p_persona->>'vinculo_id', '')::bigint; v_rid bigint := nullif(p_persona->>'ref_id', '')::bigint;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_canal not in ('whatsapp', 'llamada') then raise exception 'Elija WhatsApp o llamada'; end if;
  if p_resultado not in ('enviado', 'avisara', 'otro_numero', 'otra_direccion', 'no_sabe', 'no_contactar', 'sin_respuesta') then raise exception 'Elija un resultado válido'; end if;
  if p_resultado in ('otro_numero', 'otra_direccion') and nullif(trim(p_dato), '') is null then raise exception 'Escriba el dato que le dieron'; end if;
  v_cid := _fam_cli_de_clave(p_clave);
  if v_cid is null then raise exception 'El cliente no está en VerifiCrédito'; end if;
  -- la persona tiene que ser de este cliente (no se acepta cualquier número)
  select p.nombre, p.tel, p.parentesco, p.tipo into v_nom, v_tel, v_par, v_tipo from _fam_personas(v_cid) p
   where (v_vid is not null and p.vinculo_id = v_vid) or (v_rid is not null and p.ref_id = v_rid)
      or (v_vid is null and v_rid is null and p.tel = _cl_tel(p_persona->>'tel')) limit 1;
  if v_nom is null then raise exception 'Esa persona no está en la familia ni en las referencias del cliente'; end if;
  if v_tel is null then raise exception 'Esa persona no tiene número'; end if;
  v_u := _fam_ultimo(v_tel);
  if coalesce((v_u->>'no_contactar')::boolean, false) then raise exception 'Esta persona pidió no ser contactada'; end if;
  if (v_u->>'otra_vez')::date > _cobro_hoy() then raise exception 'Ya se le contactó esta semana. Se le puede volver a contactar desde el %', to_char((v_u->>'otra_vez')::date, 'DD/MM'); end if;
  if not (v_hor->>'ok')::boolean then raise exception 'Fuera del horario permitido. %', v_hor->>'txt'; end if;
  if v_tipo = 'aval' and not exists (select 1 from cobro_gestiones where clave = p_clave and resultado <> 'tercero' and creado_en > now() - interval '30 days') then
    raise exception 'Primero gestione al cliente antes de contactar al aval'; end if;
  v_txt := (case v_tipo when 'aval' then 'Aval: ' else 'Familia: ' end) || v_nom || coalesce(' (' || _fam_label(v_par) || ')', '') || ' por ' ||
           (case p_canal when 'whatsapp' then 'WhatsApp' else 'llamada' end) || '. ' ||
           (case p_resultado when 'enviado' then 'Se le pidió que el cliente nos escriba.' when 'avisara' then 'Dijo que le avisa.'
              when 'otro_numero' then 'Dio otro número: ' || trim(p_dato) || '.' when 'otra_direccion' then 'Dio otra dirección: ' || trim(p_dato) || '.'
              when 'no_sabe' then 'No sabe dónde está.' when 'no_contactar' then 'Pidió no ser contactado.' else 'No respondió.' end) ||
           coalesce(' ' || nullif(trim(p_comentario), ''), '');
  g := cobro_gestion_guardar(p_clave, p_canal, 'tercero', v_txt, null, null);
  insert into cobro_familia_contactos (cliente_id, clave, vinculo_id, ref_id, persona_nombre, persona_tel, parentesco, tipo, canal, resultado, dato, comentario, gestion_id)
  values (v_cid, p_clave, v_vid, v_rid, v_nom, v_tel, v_par, case when v_tipo = 'aval' then 'aval' else 'familia' end, p_canal, p_resultado,
          nullif(trim(p_dato), ''), nullif(trim(p_comentario), ''), (g->>'id')::bigint) returning id into v_id;
  return jsonb_build_object('id', v_id, 'gestion_id', g->>'id');
end $$;

-- La respuesta que dio después (sin contar otro contacto): se anota en el contacto y en la gestión
create or replace function public.cobro_familia_resultado(p_id bigint, p_resultado text, p_dato text default null, p_comentario text default null)
returns void language plpgsql security definer set search_path to 'public' as $$
declare k cobro_familia_contactos;
begin
  select * into k from cobro_familia_contactos where id = p_id; if k.id is null then raise exception 'Contacto no encontrado'; end if;
  if not _cobro_puede_cliente(k.clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_resultado not in ('avisara', 'otro_numero', 'otra_direccion', 'no_sabe', 'no_contactar', 'sin_respuesta') then raise exception 'Elija un resultado válido'; end if;
  if p_resultado in ('otro_numero', 'otra_direccion') and nullif(trim(p_dato), '') is null then raise exception 'Escriba el dato que le dieron'; end if;
  update cobro_familia_contactos set resultado = p_resultado, dato = coalesce(nullif(trim(p_dato), ''), dato),
         comentario = coalesce(nullif(trim(p_comentario), ''), comentario), actualizado_en = now() where id = p_id;
  if k.gestion_id is not null then
    update cobro_gestiones set comentario = coalesce(comentario, '') || ' Respuesta: ' ||
      (case p_resultado when 'avisara' then 'dijo que le avisa' when 'otro_numero' then 'dio otro número: ' || trim(p_dato)
         when 'otra_direccion' then 'dio otra dirección: ' || trim(p_dato) when 'no_sabe' then 'no sabe dónde está'
         when 'no_contactar' then 'pidió no ser contactado' else 'no respondió' end) || '.' || coalesce(' ' || nullif(trim(p_comentario), ''), '')
     where id = k.gestion_id;
  end if;
end $$;

-- Para la lista de Cobro: cuántas personas con número tiene cada cliente para ayudar a localizarlo
create or replace function public.cobro_familia_conteo() returns jsonb language sql stable security definer set search_path to 'public' as $$
  with t as (
    select cliente_id cid, _cl_tel(coalesce((select telefono from clientes where id = v.pariente_id), v.telefono)) tel from clientes_vinculos v where estado = 'confirmado'
    union select pariente_id, _cl_tel((select telefono from clientes where id = v.cliente_id)) from clientes_vinculos v where estado = 'confirmado' and pariente_id is not null
    union select cliente_id, _cl_tel(celular) from clientes_referencias
  ), n as (select cid, count(distinct tel) n from t where length(tel) = 8 group by cid)
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select _cobro_clave_cli(cid) k, n from n) x
   where _cobro_todo() or _cobro_puede_cliente(k)
$$;

-- Buscar un cliente para marcarlo como familiar (también para el gestor de cobro de ese cliente)
create or replace function public.cliente_buscar_familia(p_cliente_id bigint, p_q text) returns jsonb language sql stable security definer set search_path to 'public' as $$
  select case when not _fam_puede_cli(p_cliente_id) or length(trim(coalesce(p_q, ''))) < 3 then '[]'::jsonb else (
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'telefono', telefono) order by nombre), '[]'::jsonb) from (
      select id, nombre, telefono from clientes
       where id <> p_cliente_id and not coalesce(es_prueba, false)
         and (_rf_key(nombre) like '%' || _rf_key(p_q) || '%' or (length(_cl_tel(p_q)) = 8 and _cl_tel(telefono) = _cl_tel(p_q)) or dni = trim(p_q))
       order by nombre limit 8) x) end
$$;

-- ---------- permisos: solo por las funciones
revoke all on public.clientes_vinculos, public.cobro_familia_contactos from anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['_fam_pars()', '_fam_inv(text,text)', '_fam_label(text)', '_fam_par_txt(text)', '_fam_cli_de_clave(text)', '_fam_estado(text)', '_fam_horario()',
    '_fam_puede_cli(bigint)', '_fam_sugerencias(bigint)', '_fam_lazos(bigint)', '_fam_hoja(bigint)', '_fam_personas(bigint)', '_fam_ultimo(text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['cliente_familia(bigint)', 'cliente_vinculo_guardar(bigint,bigint,bigint,text,text,text,boolean,text,text)',
    'cliente_vinculo_descartar(bigint,bigint,text)', 'cliente_vinculo_borrar(bigint)', 'cobro_familia(text)', 'cobro_familia_registrar(text,jsonb,text,text,text,text)',
    'cobro_familia_resultado(bigint,text,text,text)', 'cobro_familia_conteo()', 'cliente_buscar_familia(bigint,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
