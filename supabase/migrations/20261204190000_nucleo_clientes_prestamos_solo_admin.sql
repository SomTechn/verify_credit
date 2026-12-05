-- Mientras se prueba el módulo de Clientes/Préstamos, se restringe a admin (antes incluía asesor/analista).
create or replace function public._nuc_puede_ver()
returns boolean language sql stable security definer set search_path = public as $$ select tiene_rol('admin') $$;

create or replace function public._nuc_puede_editar()
returns boolean language sql stable security definer set search_path = public as $$ select tiene_rol('admin') $$;
