-- Ajustes aplicados durante la copia de los 40 clientes de Gestión Telefónica (21-22 dic 2026).
-- Ya están en la base (se aplicaron con execute_sql); este archivo deja el repositorio igual a la base.
-- 1) Días de pago: fin de mes (28 al 31) cuenta como 30. 2) _yit_gen: plan de pago compacto de YIT expandido en la base.
-- 3) Teléfonos: no se borran los existentes; el principal es el marcado en YIT o, si no, el más nuevo.

create or replace function public._yit_gen(s jsonb) returns jsonb
language plpgsql immutable set search_path = public as $function$
declare out jsonb := '[]'; f date := (s->>'d')::date; dia int := extract(day from (s->>'d')::date); n int := (s->>'n')::int;
  c numeric := (s->>'c')::numeric; it numeric := (s->>'i')::numeric; b numeric := (s->>'b')::numeric; pag int := coalesce((s->>'pag')::int, 0);
  fr text := coalesce(s->>'f', 'q'); o jsonb; mo numeric; bal numeric; da int; fin int; i int;
begin
  for i in 1..n loop
    o := s->'o'->(i::text);
    mo := coalesce((o->>'m')::numeric, 0);
    bal := coalesce((o->>'b')::numeric, case when i <= pag then 0 else b end);
    da := coalesce((o->>'da')::int, 0);
    out := out || jsonb_build_array(jsonb_build_array(i, f, da, c, it, mo, round(c + it + mo, 2), bal));
    if fr = 's' then f := f + 7;
    elsif fr = 'm' then f := (date_trunc('month', f) + interval '1 month')::date; fin := extract(day from (date_trunc('month', f) + interval '1 month - 1 day'))::int; f := f + (least(dia, fin) - 1);
    else
      if extract(day from f) = 15 then fin := extract(day from (date_trunc('month', f) + interval '1 month - 1 day'))::int; f := date_trunc('month', f)::date + (least(30, fin) - 1);
      else f := (date_trunc('month', f) + interval '1 month')::date + 14; end if;
    end if;
  end loop;
  return out;
end $function$;

create or replace function public._yit_copiar_cliente(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $function$
declare
  v_cid bigint := (p->>'cid')::bigint; c jsonb := p->'cli'; x jsonb; q jsonb; v_pid bigint; v_dom bigint;
  v_tipo text; v_mod text; v_frec text; v_bal numeric; v_cap numeric; v_hoy date := (now() at time zone 'America/Tegucigalpa')::date;
  v_dias int[]; n_pr int := 0; n_cu int := 0; n_pg int := 0; v_tel text; v_cod text; v_num text;
begin
  if v_cid is null or not exists (select 1 from clientes where id = v_cid) then raise exception 'Cliente % no existe', v_cid; end if;
  perform set_config('vc.sin_historial', '1', true);
  insert into yit_copia_antes (cliente_id, tabla, datos) values
    (v_cid, 'clientes', (select to_jsonb(k) from clientes k where id = v_cid)),
    (v_cid, 'domicilios_referencias_telefonos', jsonb_build_object(
      'domicilios', (select coalesce(jsonb_agg(to_jsonb(d)), '[]') from clientes_domicilios d where d.cliente_id = v_cid),
      'referencias', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from clientes_referencias r where r.cliente_id = v_cid),
      'telefonos', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from cliente_telefonos t where t.cliente_id = v_cid))),
    (v_cid, 'prestamos', (select coalesce(jsonb_agg(to_jsonb(pr)), '[]') from prestamos pr where pr.cliente_id = v_cid and pr.origen = 'importado_yit'));

  update clientes set
    fecha_nacimiento = coalesce(nullif(c->>'nacimiento', '')::date, fecha_nacimiento),
    sexo = coalesce(nullif(c->>'sexo', ''), sexo),
    nota_contacto = nullif(c->>'nota_contacto', ''),
    estado_credito = nullif(c->>'aprobacion', ''),
    privado = coalesce((c->>'privado')::boolean, false),
    nota_credito = nullif(c->>'nota_credito', ''),
    limite_credito = coalesce(nullif(c->>'limite', '')::numeric, limite_credito),
    ingreso_verificado = nullif(c->>'ingresos', '')::numeric,
    tipo_cliente = nullif(c->>'tipo_cliente', ''),
    cartera_id = coalesce((select id from carteras where nombre = c->>'cartera'), cartera_id),
    yit_id = coalesce(nullif(p->>'yit_id', '')::int, yit_id),
    yit_registrado_en = coalesce(nullif(p->>'registrado_en', '')::timestamptz, yit_registrado_en),
    yit_primer_prestamo = nullif(p->>'primer_prestamo', '')::date,
    yit_copiado_en = now(), actualizado_en = now()
  where id = v_cid;

  if jsonb_array_length(coalesce(p->'tels', '[]')) > 0 then
    -- (no se borran los que ya había: YIT solo deja leer el principal)
    for x in select * from jsonb_array_elements(p->'tels') order by (value->>'en') loop
      v_tel := regexp_replace(x->>'n', '\D', '', 'g');
      if length(v_tel) = 11 and v_tel like '504%' then v_cod := '504'; v_num := substr(v_tel, 4);
      elsif length(v_tel) = 8 then v_cod := '504'; v_num := v_tel;
      else select o_codigo, o_numero into v_cod, v_num from _tel_leer('+' || v_tel); end if;
      if v_num is null or v_num = '' or exists (select 1 from cliente_telefonos where cliente_id = v_cid and codigo = v_cod and numero = v_num) then continue; end if;
      insert into cliente_telefonos (cliente_id, pais, codigo, numero, completo, principal, creado_en)
      values (v_cid, case when v_cod = '504' then 'HN' else 'XX' end, v_cod, v_num, _tel_largo_ok(v_cod, length(v_num)), false, coalesce(nullif(x->>'en', '')::timestamptz, now()));
    end loop;
    update cliente_telefonos set principal = false where cliente_id = v_cid and principal;
    update cliente_telefonos set principal = true where id = coalesce(
      (select t.id from cliente_telefonos t, jsonb_array_elements(p->'tels') e where t.cliente_id = v_cid and (e->>'pri')::boolean
         and t.codigo || t.numero = case when length(regexp_replace(e->>'n', '\D', '', 'g')) = 8 then '504' else '' end || regexp_replace(e->>'n', '\D', '', 'g') limit 1),
      (select id from cliente_telefonos where cliente_id = v_cid order by creado_en desc, id desc limit 1));
    perform _tel_sync(v_cid);
  end if;

  delete from clientes_referencias where cliente_id = v_cid;
  insert into clientes_referencias (cliente_id, nombre, celular, parentesco, creado_en)
  select v_cid, r->>'nombre', regexp_replace(regexp_replace(coalesce(r->>'tel', ''), '\D', '', 'g'), '^504(\d{8})$', '\1'), nullif(r->>'parentesco', ''), coalesce(nullif(r->>'en', '')::timestamptz, now())
  from jsonb_array_elements(coalesce(p->'refs', '[]')) r;

  if jsonb_array_length(coalesce(p->'doms', '[]')) > 0 then
    delete from clientes_domicilios_historial where cliente_id = v_cid and origen = 'yit';
    delete from clientes_domicilios where cliente_id = v_cid;
    for x in select * from jsonb_array_elements(p->'doms') loop
      insert into clientes_domicilios (cliente_id, tipo, direccion, departamento, ciudad, sector, colonia, referencia, empresa, cargo, fecha_ingreso, salario, prestaciones, tipo_vivienda, vigente, desde, motivo_cambio, creado_en)
      values (v_cid, x->>'tipo', case when x->>'tipo' = 'casa' then x->>'nombre' end, x->>'depto', x->>'ciudad', x->>'sector', x->>'barrio', x->>'ref',
        case when x->>'tipo' = 'trabajo' then x->>'nombre' end, case when x->>'tipo' = 'trabajo' then nullif(x->>'puesto', '') end,
        case when x->>'tipo' = 'trabajo' then nullif(x->>'antig', '')::date end, nullif(x->>'salario', '')::numeric,
        case x->>'prest' when 'Si' then true when 'No' then false end, nullif(x->>'vivienda', ''), coalesce((x->>'vig')::boolean, false),
        coalesce(nullif(x->>'antig', '')::date, nullif(x->>'en', '')::date), case when not coalesce((x->>'vig')::boolean, false) then 'Según YIT: no es la dirección actual' end, now())
      returning id into v_dom;
      insert into clientes_domicilios_historial (cliente_id, domicilio_id, evento, en, usuario, nota, origen, datos)
      values (v_cid, v_dom, 'version', coalesce(nullif(x->>'en', '')::timestamptz, now()), nullif(x->>'usuario', ''), nullif(x->>'nota', ''), 'yit',
        jsonb_strip_nulls(jsonb_build_object('yit_id', nullif(x->>'yit_id', '')::int, 'actual', (x->>'vig')::boolean)));
    end loop;
  end if;

  delete from clientes_perfil_historial where cliente_id = v_cid and origen = 'yit';
  insert into clientes_perfil_historial (cliente_id, en, usuario, tipo, datos, origen)
  select v_cid, (h->>'en')::timestamptz, nullif(h->>'usuario', ''), coalesce(h->>'tipo', 'perfil'), coalesce(h->'datos', '{}'), 'yit'
  from jsonb_array_elements(coalesce(p->'hist', '[]')) h;

  if exists (select 1 from prestamos pr where pr.cliente_id = v_cid and pr.origen = 'importado_yit' and (
       exists (select 1 from prestamos_abonos a where a.prestamo_id = pr.id) or exists (select 1 from prestamos_pagos g where g.prestamo_id = pr.id)
       or exists (select 1 from cj_movimientos m where m.prestamo_id = pr.id) or exists (select 1 from prestamos_cartera_historial h where h.prestamo_id = pr.id))) then
    raise exception 'El cliente % tiene pagos o movimientos en VerifyCredit sobre préstamos de YIT; revisar a mano', v_cid;
  end if;
  delete from prestamos where cliente_id = v_cid and origen = 'importado_yit';
  for x in select * from jsonb_array_elements(coalesce(p->'prs', '[]')) loop
    if jsonb_typeof(x->'cuotas') = 'object' then x := jsonb_set(x, '{cuotas}', _yit_gen(x->'cuotas')); end if;
    v_tipo := upper(x->>'tipo');
    v_mod := case when v_tipo like 'PREST%' then 'solo_interes' else 'nivelado' end;
    v_frec := case when v_tipo like '%SEMANAL%' then 'semanal' when v_tipo like '%MENSUAL%' then 'mensual' else 'quincenal' end;
    select array_agg(dd order by dd) into v_dias from (select distinct case when extract(day from (e->>1)::date) >= 28 then 30 else extract(day from (e->>1)::date)::int end dd
      from jsonb_array_elements(x->'cuotas') e) s;
    if v_frec = 'semanal' then v_dias := null; end if;
    v_bal := (x->>'saldo')::numeric;
    insert into prestamos (cliente_id, modalidad, frecuencia, monto, tasa, plazo, fecha_desembolso, estado, origen, notas, saldo_capital, saldo_cuotas, saldo_mora, saldo_total, saldo_en,
      dias_pago, cartera_id, yit_prestamo_id, yit_tipo, yit_plan_completo)
    values (v_cid, v_mod, v_frec, (x->>'monto')::numeric, nullif(substring(x->>'tipo' from '([0-9.]+)%'), '')::numeric, jsonb_array_length(x->'cuotas'), (x->>'fecha')::date,
      case when v_bal > 0.005 then 'activo' else 'cancelado' end, 'importado_yit',
      'Copiado de YIT el ' || to_char(v_hoy, 'YYYY-MM-DD') || ' con plan y pagos completos.' || coalesce(' ' || nullif(x->>'nota', ''), ''),
      v_bal,
      coalesce((select sum((e->>7)::numeric) from jsonb_array_elements(x->'cuotas') e where (e->>1)::date < v_hoy), 0),
      coalesce((select sum((e->>5)::numeric) from jsonb_array_elements(x->'cuotas') e), 0),
      v_bal, v_hoy, v_dias, case when v_bal > 0.005 then (select id from carteras where nombre = c->>'cartera') end,
      (x->>'n')::int, x->>'tipo', true)
    returning id into v_pid;
    n_pr := n_pr + 1;
    for q in select * from jsonb_array_elements(x->'cuotas') loop
      v_cap := (q->>3)::numeric;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota, cap_pendiente, int_pendiente, mora, yit_balance, yit_dias)
      values (v_pid, (q->>0)::int, (q->>1)::date, v_cap, (q->>4)::numeric, (q->>6)::numeric,
        case when v_mod = 'solo_interes' then 0 else least((q->>7)::numeric, v_cap) end,
        case when v_mod = 'solo_interes' then (q->>7)::numeric else greatest((q->>7)::numeric - least((q->>7)::numeric, v_cap), 0) end,
        (q->>5)::numeric, (q->>7)::numeric, (q->>2)::int);
      n_cu := n_cu + 1;
    end loop;
    insert into prestamos_yit_pagos (prestamo_id, yit_id, documento, fecha, valor, es_desembolso)
    select v_pid, (g->>0)::int, g->>1, (g->>2)::date, (g->>3)::numeric, coalesce((g->>4)::boolean, false) from jsonb_array_elements(coalesce(x->'pagos', '[]')) g;
    get diagnostics n_pg = row_count;
  end loop;
  return jsonb_build_object('cliente', v_cid, 'prestamos', n_pr, 'cuotas', n_cu);
end $function$;
revoke all on function public._yit_copiar_cliente(jsonb) from public, anon, authenticated;
