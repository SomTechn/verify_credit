-- Historial de cambios del perfil de crédito (pedido de Somar 21-dic-2026, al migrar la cartera Gestión Telefónica de YIT).
-- Cada fila es una foto del perfil después del cambio, como el "Historial de cambios" de YIT:
-- aprobación, privado, nota de crédito, límite, ingresos comprobados, cartera y tipo de cliente.
-- origen 'yit' = copiado de YIT (con la fecha y el usuario que muestra YIT); 'vc' = cambio hecho en VerifyCredit.
create table if not exists public.clientes_perfil_historial (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  en timestamptz not null default now(),
  usuario text,
  tipo text not null default 'perfil',          -- 'perfil' (actualización de perfil) o 'cartera' (migración de cartera)
  datos jsonb not null default '{}'::jsonb,     -- {aprobacion, privado, nota_credito, limite, ingresos, cartera, tipo_cliente}
  origen text not null default 'vc',
  creado_en timestamptz not null default now()
);
create index if not exists clientes_perfil_historial_cli on public.clientes_perfil_historial (cliente_id, en desc);
alter table public.clientes_perfil_historial enable row level security;
revoke all on public.clientes_perfil_historial from anon, authenticated;

-- Foto del perfil desde VerifyCredit cada vez que cambia algo del perfil de crédito
create or replace function public._cl_perfil_historial() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (new.estado_credito, new.privado, new.nota_credito, new.limite_credito, new.ingreso_verificado, new.cartera_id, new.tipo_cliente)
     is not distinct from (old.estado_credito, old.privado, old.nota_credito, old.limite_credito, old.ingreso_verificado, old.cartera_id, old.tipo_cliente) then
    return new;
  end if;
  if coalesce(current_setting('vc.sin_historial', true), '') = '1' then return new; end if;   -- copias de YIT: el historial viene de YIT
  insert into clientes_perfil_historial (cliente_id, usuario, tipo, datos, origen)
  values (new.id, (select nombre from perfiles where id = auth.uid()),
    case when (new.estado_credito, new.privado, new.nota_credito, new.limite_credito, new.ingreso_verificado, new.tipo_cliente)
              is not distinct from (old.estado_credito, old.privado, old.nota_credito, old.limite_credito, old.ingreso_verificado, old.tipo_cliente)
         then 'cartera' else 'perfil' end,
    jsonb_strip_nulls(jsonb_build_object('aprobacion', new.estado_credito, 'privado', new.privado, 'nota_credito', new.nota_credito,
      'limite', new.limite_credito, 'ingresos', new.ingreso_verificado,
      'cartera', (select nombre from carteras where id = new.cartera_id), 'tipo_cliente', new.tipo_cliente)), 'vc');
  return new;
end $$;
drop trigger if exists cl_perfil_historial on public.clientes;
create trigger cl_perfil_historial after update on public.clientes for each row execute function public._cl_perfil_historial();

create or replace function public.cliente_perfil_historial(p_cliente_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'en', h.en, 'usuario', h.usuario, 'tipo', h.tipo, 'datos', h.datos, 'origen', h.origen)
    order by h.en desc, h.id desc), '[]'::jsonb) from clientes_perfil_historial h where h.cliente_id = p_cliente_id);
end $$;
revoke all on function public.cliente_perfil_historial(bigint) from public, anon;
grant execute on function public.cliente_perfil_historial(bigint) to authenticated;
