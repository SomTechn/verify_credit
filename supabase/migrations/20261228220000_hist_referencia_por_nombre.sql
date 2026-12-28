-- Referencia por nombre (pedido de Somar, 28-dic-2026: "necesito saber si también porque el cliente es referencia de otro saldría como alerta").
-- Antes, "Sistema anterior" solo encontraba que el cliente es referencia de otro si su TELÉFONO coincidía con el de la referencia.
-- Si la solicitud aún no tiene el teléfono del cliente (borrador) o la referencia se anotó con otro número, no salía nada.
-- Ahora también se busca el NOMBRE del cliente entre las referencias (hist_telefonos.quien y hist_clientes.referencia).
-- Coincide si todas las palabras del nombre de la referencia (sin parentesco ni teléfonos) están en el nombre del cliente,
-- con al menos un nombre y un apellido. Ej.: "Rafael Hernandez (primo)" ↔ "Rafael Enrique Hernandez Perdomo".
-- Es una coincidencia posible (puede ser otra persona con el mismo nombre); la app la muestra aparte con el teléfono para comparar.

create or replace function public._hist_ref_palabras(t text) returns text[]
language sql immutable as $$
  select coalesce(array(select w from unnest(string_to_array(coalesce(public.hist_norm(t), ''), ' ')) w
    where w !~ '[0-9]' and length(w) >= 2 and not (w = any(array['de','del','la','las','los','el','y','e','primo','prima','tio','tia','hermano','hermana',
      'mama','mami','papa','madre','padre','esposo','esposa','hijo','hija','amigo','amiga','cunado','cunada','suegro','suegra','sobrino','sobrina','abuelo',
      'abuela','abuelita','novio','novia','vecino','vecina','companero','companera','compa','jefe','jefa','trabajo','conocido','conocida','confianza','nieto',
      'nieta','yerno','nuera','pareja','compadre','comadre','padrino','madrina','cliente','nuestro','solicitante','referencia','ref','familiar','sra','sr',
      'don','dona','lic','ing','hermanastro','hermanastra','media','medio','prof','tel','cel','celular','telefono','no','sin']))), '{}'::text[])
$$;

-- Palabras de los nombres de referencia ya calculadas, con índice, para que la búsqueda sea rápida (sin esto tardaba ~1.3 s).
alter table public.hist_telefonos add column if not exists ref_pal text[] generated always as (case when rol <> 'cliente' then public._hist_ref_palabras(quien) end) stored;
alter table public.hist_clientes add column if not exists ref_pal text[] generated always as (public._hist_ref_palabras(referencia)) stored;
create index if not exists hist_telefonos_ref_pal on public.hist_telefonos using gin (ref_pal);
create index if not exists hist_clientes_ref_pal on public.hist_clientes using gin (ref_pal);

CREATE OR REPLACE FUNCTION public.hist_buscar(p_dni text, p_nombre text, p_tels jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare d text := nullif(regexp_replace(coalesce(p_dni, ''), '\D', '', 'g'), ''); nn text := hist_norm(p_nombre);
  w text[]; ape text; res jsonb;
  cw text[] := _hist_ref_palabras(p_nombre); cnom text[]; cape text[];
begin
  if coalesce(mi_rol(), '') not in ('admin', 'analista', 'asesor', 'asistente') and not _cred_sup() then raise exception 'Sin permiso'; end if;
  if d is not null and length(d) < 8 then d := null; end if;
  if nn is not null and length(nn) < 8 then nn := null; end if;
  w := string_to_array(coalesce(nn, ''), ' ');
  if coalesce(array_length(w, 1), 0) >= 3 then ape := w[array_length(w, 1) - 1] || ' ' || w[array_length(w, 1)]; end if;
  -- Nombre del cliente para buscarlo entre las referencias: nombres = todo menos las dos últimas palabras; apellidos = las dos últimas
  if cardinality(cw) >= 3 then
    cnom := cw[1:cardinality(cw) - 2]; cape := cw[cardinality(cw) - 1:cardinality(cw)];
  end if;

  with mios as (
    select distinct on (x->>'t', x->>'rol') x->>'t' t, coalesce(x->>'rol', 'cliente') rol, x->>'quien' quien
    from jsonb_array_elements(coalesce(p_tels, '[]'::jsonb)) x where (x->>'t') ~ '^[0-9]{8}$'
  ), th as (
    select h.fuente, h.cliente_cod, jsonb_agg(distinct jsonb_build_object('t', m.t, 'mi_rol', m.rol, 'mi_quien', m.quien, 'su_rol', h.rol, 'su_quien', h.quien, 'f', h.fecha)) hits,
      (select count(distinct h2.cliente_cod) from hist_telefonos h2 where h2.tel = min(h.tel)) compartido
    from mios m join hist_telefonos h on h.tel = m.t group by h.fuente, h.cliente_cod
  ), rseg as (
    -- Cada nombre de referencia por separado ("Maria Erazo tia / Rafael Hernandez primo" son dos)
    select h.fuente, h.cliente_cod cod, h.tel, s.seg, cardinality(regexp_split_to_array(h.quien, '\s*[/,;|]+\s*')) nseg, 1 pri
    from hist_telefonos h cross join lateral regexp_split_to_table(h.quien, '\s*[/,;|]+\s*') s(seg)
    where cape is not null and h.ref_pal && cape and h.ref_pal && cnom
    union all
    select c.fuente, c.cod, null, s.seg, 2, 0
    from hist_clientes c cross join lateral regexp_split_to_table(c.referencia, '\s*[/,;|]+\s*') s(seg)
    where cape is not null and c.ref_pal && cape and c.ref_pal && cnom
  ), rm as (
    select fuente, cod, pri, _hist_ref_palabras(seg) r,
      coalesce(substring(regexp_replace(seg, '(\d)[\s-]+(\d)', '\1\2', 'g') from '(\d{8})'), case when nseg = 1 then tel end) tel,
      btrim(regexp_replace(regexp_replace(seg, '[0-9][0-9\s-]{6,}[0-9]', ' ', 'g'), '\s+', ' ', 'g'), ' /-:.') quien
    from rseg
  ), rn as (
    -- Por cada referencia que coincide: su texto (primero el de la hoja original) y sus teléfonos
    select fuente, cod, jsonb_agg(jsonb_build_object('quien', quien, 'tels', tels) order by cardinality(tels) desc) hits from (
      select fuente, cod, r, (array_agg(quien order by pri, length(quien)))[1] quien,
        coalesce(array_agg(tel order by pri, tel) filter (where tel is not null), '{}') tels
      from rm where cardinality(r) >= 2 and r <@ cw and r && cnom and r && cape
      group by fuente, cod, r) x
    group by fuente, cod
  ), ids as (
    select x.id from hist_clientes x where d is not null and x.dni = d
    union select x.id from hist_clientes x where nn is not null and x.nombre_n = nn
    union select x.id from hist_clientes x where ape is not null and x.apellidos_n = ape
    union select x.id from th join hist_clientes x on x.fuente = th.fuente and x.cod = th.cliente_cod
    union select x.id from rn join hist_clientes x on x.fuente = rn.fuente and x.cod = rn.cod
  ), cand0 as (
    select c.*, (d is not null and c.dni = d) p_dni, (nn is not null and c.nombre_n = nn) p_nom,
      (ape is not null and c.apellidos_n = ape and not (nn is not null and c.nombre_n = nn)) p_ape, th.hits, th.compartido, rn.hits ref_hits,
      upper(btrim(coalesce(c.zona, ''))) = any(_hist_cart_rechazo(c.fuente)) cart_rech
    from ids join hist_clientes c on c.id = ids.id left join th on th.fuente = c.fuente and th.cliente_cod = c.cod
      left join rn on rn.fuente = c.fuente and rn.cod = c.cod
  ), cand as (
    -- Si es el mismo cliente (identidad o nombre), su propio registro no puede tenerlo de referencia
    select k.*, case when k.p_dni or k.p_nom then null else k.ref_hits end ref_nom from cand0 k
  ), pr as (
    select k.fuente, k.cod,
      coalesce(jsonb_agg(jsonb_build_object('cod', p.cod, 'fecha', p.fecha, 'monto', p.monto, 'saldo', p.saldo, 'cuotas', p.cuotas, 'modalidad', p.modalidad,
        'nota', p.nota, 'arreglo', p.arreglo, 'arreglo_no_cuenta', p.arreglo and not _hist_arreglo_vale(p.fuente, p.cliente_cod, p.fecha), 'refi', p.refi, 'viene_de', p.viene_de, 'ultimo_pago', p.ultimo_pago, 'dias_atraso', p.dias_atraso,
        'zona', p.zona, 'cancelado', p.cancelado) order by p.fecha desc nulls last) filter (where p.id is not null), '[]'::jsonb) lista,
      count(p.id) n, count(p.id) filter (where p.arreglo and _hist_arreglo_vale(p.fuente, p.cliente_cod, p.fecha)) n_arr, max(p.fecha) ultimo
    from cand k left join hist_prestamos p on p.fuente = k.fuente and p.cliente_cod = k.cod group by k.fuente, k.cod
  ), fin as (
    select k.*, pr.lista, pr.n, pr.n_arr, pr.ultimo, f.nombre fuente_nombre,
      case when k.p_dni then 1 when k.p_nom then 2 when k.hits is not null then 3 when k.ref_nom is not null then 4 else 5 end fuerza,
      (k.arreglo or k.bloqueado or k.incobrable or k.rechazado or k.cart_rech or pr.n_arr > 0) malo
    from cand k join pr on pr.fuente = k.fuente and pr.cod = k.cod join hist_fuentes f on f.clave = k.fuente
  ), sel as (
    select * from fin where fuerza < 4
    union all
    select * from (select * from fin where fuerza = 4 order by malo desc, ultimo desc nulls last limit 10) a
    union all
    select * from (select * from fin where fuerza = 5 order by malo desc, ultimo desc nulls last limit 12) b
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'fuente', s.fuente, 'fuente_nombre', s.fuente_nombre, 'cod', s.cod, 'nombre', s.nombre, 'dni', s.dni_txt, 'telefono', s.telefono,
      'direccion', s.direccion, 'sector', s.sector, 'ciudad', s.ciudad, 'referencia', s.referencia, 'nota', s.nota, 'estado', s.estado,
      'modalidad', s.modalidad, 'zona', s.zona, 'ruta', s.ruta, 'tipo_cliente', s.tipo_cliente, 'limite', s.limite, 'fecha_reg', s.fecha_reg,
      'arreglo', s.arreglo or s.n_arr > 0, 'bloqueado', s.bloqueado, 'incobrable', s.incobrable, 'rechazado', s.rechazado, 'cartera_rechazo', s.cart_rech, 'malo', s.malo,
      'por_dni', s.p_dni, 'por_nombre', s.p_nom, 'por_apellidos', s.p_ape and s.ref_nom is null, 'tels', s.hits, 'compartido', s.compartido, 'ref_nombre', s.ref_nom,
      'prestamos', s.lista, 'n_prestamos', s.n, 'n_arreglos', s.n_arr, 'extra', s.extra
    ) order by s.fuerza, s.malo desc, s.ultimo desc nulls last), '[]'::jsonb) into res
  from sel s;
  return jsonb_build_object('clientes', res, 'fuentes', (select count(*) from hist_fuentes f where exists (select 1 from hist_clientes c where c.fuente = f.clave)));
end $function$;
