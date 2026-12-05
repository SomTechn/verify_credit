-- Teléfonos del cliente: varios números, uno principal, con país (el cliente puede mudarse al extranjero).
-- clientes.telefono sigue siendo el espejo del principal (el resto del sistema lo usa para buscar y cruzar).

-- ---------- Largo válido del número nacional por código de país ----------
create or replace function public._tel_largo_ok(p_codigo text, p_n int)
returns boolean language sql immutable as $$
  select case p_codigo
    when '504' then p_n = 8      -- Honduras
    when '503' then p_n = 8      -- El Salvador
    when '502' then p_n = 8      -- Guatemala
    when '505' then p_n = 8      -- Nicaragua
    when '506' then p_n = 8      -- Costa Rica
    when '507' then p_n between 7 and 8   -- Panamá
    when '53'  then p_n = 8      -- Cuba
    when '1'   then p_n = 10     -- EE. UU., Canadá y Caribe
    when '52'  then p_n = 10     -- México
    when '57'  then p_n = 10     -- Colombia
    when '58'  then p_n = 10     -- Venezuela
    when '54'  then p_n = 10     -- Argentina
    when '55'  then p_n between 10 and 11 -- Brasil
    when '593' then p_n = 9      -- Ecuador
    when '51'  then p_n = 9      -- Perú
    when '56'  then p_n = 9      -- Chile
    when '34'  then p_n = 9      -- España
    when '33'  then p_n = 9      -- Francia
    when '39'  then p_n between 9 and 10  -- Italia
    when '49'  then p_n between 10 and 11 -- Alemania
    when '44'  then p_n = 10     -- Reino Unido
    else p_n between 7 and 14    -- otros países: largo internacional genérico
  end
$$;

-- ---------- Tabla ----------
create table if not exists public.cliente_telefonos (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  pais text not null default 'HN',
  codigo text not null default '504',
  numero text not null,
  principal boolean not null default false,
  completo boolean not null default true,
  creado_en timestamptz not null default now(),
  creado_por uuid default auth.uid(),
  constraint cliente_telefonos_solo_digitos check (numero ~ '^[0-9]+$' and codigo ~ '^[0-9]+$')
);
create unique index if not exists cliente_telefonos_unico on public.cliente_telefonos (cliente_id, codigo, numero);
create unique index if not exists cliente_telefonos_un_principal on public.cliente_telefonos (cliente_id) where principal;
create index if not exists cliente_telefonos_numero_idx on public.cliente_telefonos (numero);
alter table public.cliente_telefonos enable row level security;  -- sin políticas: solo se accede por las funciones

-- ---------- Texto para mostrar / guardar en clientes.telefono ----------
create or replace function public._tel_texto(p_codigo text, p_numero text)
returns text language sql immutable as $$
  select case when p_codigo = '504' then p_numero else '+' || p_codigo || p_numero end
$$;

-- ---------- Leer un texto viejo (clientes.telefono) y convertirlo en país + número ----------
create or replace function public._tel_leer(p_txt text, out o_codigo text, out o_numero text, out o_completo boolean)
language plpgsql immutable as $$
declare d text := regexp_replace(coalesce(p_txt, ''), '\D', '', 'g'); k text; c text;
begin
  if trim(coalesce(p_txt, '')) like '+%' then
    foreach k in array array['593','507','506','505','504','503','502','53','52','51','54','55','56','57','58','49','44','39','34','33','1'] loop
      if d like k || '%' and _tel_largo_ok(k, length(d) - length(k)) then
        o_codigo := k; o_numero := substr(d, length(k) + 1); o_completo := true; return;
      end if;
    end loop;
  end if;
  if length(d) = 11 and d like '504%' then d := substr(d, 4); end if;
  o_codigo := '504'; o_numero := d; o_completo := (length(d) = 8);
end $$;

-- ---------- Espejo en clientes: telefono = principal, telefono2 = el primero de los demás ----------
create or replace function public._tel_sync(p_cliente bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_p text; v_o text;
begin
  select _tel_texto(codigo, numero) into v_p from cliente_telefonos where cliente_id = p_cliente and principal;
  select _tel_texto(codigo, numero) into v_o from cliente_telefonos where cliente_id = p_cliente and not principal order by id limit 1;
  update clientes set telefono = v_p, telefono2 = v_o where id = p_cliente
    and (telefono is distinct from v_p or telefono2 is distinct from v_o);
end $$;

-- ---------- Si otro proceso (importación, alta rápida) escribe clientes.telefono, se refleja en la tabla ----------
create or replace function public._tel_desde_clientes()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record; v_id bigint; v_tiene boolean;
begin
  if nullif(trim(coalesce(new.telefono, '')), '') is not null and (tg_op = 'INSERT' or new.telefono is distinct from old.telefono) then
    select * into r from _tel_leer(new.telefono);
    if r.o_numero <> '' then
      insert into cliente_telefonos (cliente_id, pais, codigo, numero, completo)
        values (new.id, case when r.o_codigo = '504' then 'HN' else 'XX' end, r.o_codigo, r.o_numero, r.o_completo)
        on conflict (cliente_id, codigo, numero) do nothing;
      select id into v_id from cliente_telefonos where cliente_id = new.id and codigo = r.o_codigo and numero = r.o_numero;
      update cliente_telefonos set principal = false where cliente_id = new.id and principal and id <> v_id;
      update cliente_telefonos set principal = true where id = v_id and not principal;
    end if;
  end if;
  if nullif(trim(coalesce(new.telefono2, '')), '') is not null and (tg_op = 'INSERT' or new.telefono2 is distinct from old.telefono2) then
    select * into r from _tel_leer(new.telefono2);
    if r.o_numero <> '' then
      select exists (select 1 from cliente_telefonos where cliente_id = new.id and principal) into v_tiene;
      insert into cliente_telefonos (cliente_id, pais, codigo, numero, completo, principal)
        values (new.id, case when r.o_codigo = '504' then 'HN' else 'XX' end, r.o_codigo, r.o_numero, r.o_completo, not v_tiene)
        on conflict (cliente_id, codigo, numero) do nothing;
    end if;
  end if;
  return null;
end $$;
drop trigger if exists clientes_tel_sync on public.clientes;
create trigger clientes_tel_sync after insert or update of telefono, telefono2 on public.clientes
  for each row execute function public._tel_desde_clientes();

-- ---------- Pasar los teléfonos que ya existen ----------
insert into cliente_telefonos (cliente_id, pais, codigo, numero, completo, principal)
select c.id, 'HN', l.o_codigo, l.o_numero, l.o_completo, true
from clientes c, lateral _tel_leer(c.telefono) l
where nullif(trim(coalesce(c.telefono, '')), '') is not null and l.o_numero <> ''
on conflict (cliente_id, codigo, numero) do nothing;

insert into cliente_telefonos (cliente_id, pais, codigo, numero, completo, principal)
select c.id, 'HN', l.o_codigo, l.o_numero, l.o_completo, false
from clientes c, lateral _tel_leer(c.telefono2) l
where nullif(trim(coalesce(c.telefono2, '')), '') is not null and l.o_numero <> ''
on conflict (cliente_id, codigo, numero) do nothing;

-- ---------- Funciones para la app ----------
create or replace function public.cliente_telefonos(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', t.id, 'pais', t.pais, 'codigo', t.codigo, 'numero', t.numero,
      'principal', t.principal, 'completo', t.completo, 'creado_en', t.creado_en) order by t.principal desc, t.id)
    from cliente_telefonos t where t.cliente_id = p_id), '[]'::jsonb);
end $$;

-- Agrega un número o corrige uno. El primer número de un cliente siempre es de Honduras; los de otros países
-- solo se agregan cuando el cliente ya tiene uno.
create or replace function public.cliente_telefono_guardar(
  p_cliente bigint, p_id bigint, p_pais text, p_codigo text, p_numero text, p_principal boolean default false)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_n text := regexp_replace(coalesce(p_numero, ''), '\D', '', 'g'); v_c text := regexp_replace(coalesce(p_codigo, '504'), '\D', '', 'g');
        v_cant int; v_id bigint := p_id; v_pri boolean := coalesce(p_principal, false); v_pais text := upper(coalesce(nullif(trim(p_pais), ''), 'XX'));
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if not exists (select 1 from clientes where id = p_cliente) then raise exception 'Cliente no encontrado'; end if;
  select count(*) into v_cant from cliente_telefonos where cliente_id = p_cliente and id is distinct from p_id;
  if v_cant = 0 then v_c := '504'; v_pais := 'HN'; v_pri := true; end if;   -- primer número: Honduras y principal
  if v_c = '504' then
    if length(v_n) = 11 and v_n like '504%' then v_n := substr(v_n, 4); end if;
    v_pais := 'HN';
  end if;
  if v_n = '' then raise exception 'Escriba el número'; end if;
  if not _tel_largo_ok(v_c, length(v_n)) then raise exception 'El número está incompleto o tiene dígitos de más para +%', v_c; end if;
  if exists (select 1 from cliente_telefonos where cliente_id = p_cliente and codigo = v_c and numero = v_n and id is distinct from p_id) then
    raise exception 'Ese número ya está registrado para este cliente';
  end if;
  if v_id is not null then
    if p_id is not null and not exists (select 1 from cliente_telefonos where id = p_id and cliente_id = p_cliente) then raise exception 'Número no encontrado'; end if;
    if v_pri then update cliente_telefonos set principal = false where cliente_id = p_cliente and principal and id <> v_id; end if;
    update cliente_telefonos set pais = v_pais, codigo = v_c, numero = v_n, completo = true,
      principal = case when v_pri then true else principal end where id = v_id;
  else
    if v_pri then update cliente_telefonos set principal = false where cliente_id = p_cliente and principal; end if;
    insert into cliente_telefonos (cliente_id, pais, codigo, numero, principal) values (p_cliente, v_pais, v_c, v_n, v_pri) returning id into v_id;
  end if;
  perform _tel_sync(p_cliente);
  return v_id;
end $$;

create or replace function public.cliente_telefono_principal(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_cli bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select cliente_id into v_cli from cliente_telefonos where id = p_id;
  if v_cli is null then raise exception 'Número no encontrado'; end if;
  update cliente_telefonos set principal = false where cliente_id = v_cli and principal and id <> p_id;
  update cliente_telefonos set principal = true where id = p_id;
  perform _tel_sync(v_cli);
end $$;

create or replace function public.cliente_telefono_eliminar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_cli bigint; v_pri boolean;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select cliente_id, principal into v_cli, v_pri from cliente_telefonos where id = p_id;
  if v_cli is null then raise exception 'Número no encontrado'; end if;
  if v_pri and exists (select 1 from cliente_telefonos where cliente_id = v_cli and id <> p_id) then
    raise exception 'Marque otro número como principal antes de quitar este';
  end if;
  delete from cliente_telefonos where id = p_id;
  perform _tel_sync(v_cli);
end $$;

grant execute on function public.cliente_telefonos(bigint) to authenticated;
grant execute on function public.cliente_telefono_guardar(bigint, bigint, text, text, text, boolean) to authenticated;
grant execute on function public.cliente_telefono_principal(bigint) to authenticated;
grant execute on function public.cliente_telefono_eliminar(bigint) to authenticated;
